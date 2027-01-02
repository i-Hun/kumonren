//// One loop reply can have several different inputs. The send journal orders
//// them and the paid summaries between them, even across a change of engine.

import agent_loop
import audit
import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import history
import hub/reply
import model_routes
import models
import pog
import sessions
import storage
import usage
import wisp.{type Response}

pub type Stage {
  Fresh
  Reserved
  Retell
  Smaller(previous_bytes: Int)
  Exhausted
}

pub type State {
  State(round: Int, stage: Stage)
}

/// Keep all inputs under the logical reply for usage, density and tool order.
/// Numeric slash suffixes belong solely to the provider's transport retries.
pub fn id(base: String, round: Int) -> String {
  case round {
    0 -> base
    _ -> base <> "/compact-" <> int.to_string(round)
  }
}

/// Strip only the numeric transport suffix, never the input generation.
pub fn series(request: String) -> #(String, Int) {
  case model_routes.backup_of(request) {
    Some(base) -> #(base, 0)
    None -> primary_series(request)
  }
}

fn primary_series(request: String) -> #(String, Int) {
  case string.split(request, "/") {
    [turn, key, "compact-" <> round, attempt] ->
      numbered(request, turn <> "/" <> key <> "/compact-" <> round, attempt)
    [turn, key, attempt] -> numbered(request, turn <> "/" <> key, attempt)
    _ -> #(request, 1)
  }
}

fn numbered(request: String, base: String, attempt: String) -> #(String, Int) {
  case int.parse(attempt) {
    Ok(n) -> #(base, n)
    Error(Nil) -> #(request, 1)
  }
}

pub fn current(
  db: pog.Connection,
  billed: String,
  turn: String,
  number: Int,
) -> Result(State, storage.Failure) {
  let base = turn <> "/model-" <> int.to_string(number)
  use started <- result.try(usage.has_reservation(db, base))
  use <- bool.guard(!started, Ok(State(0, Fresh)))
  use attempts <- result.try(usage.attempts(db, billed, turn))
  let prefix = base <> "/"
  let #(later, earlier) =
    list.split_while(list.reverse(attempts), fn(attempt) {
      attempt.request_id != base
      && !string.starts_with(attempt.request_id, prefix)
    })
  let defect = storage.Defect("missing model reservation")
  use last <- result.try(list.first(earlier) |> result.replace_error(defect))
  use round <- result.try(generation(last.request_id))
  let answers = models.postgres(db)
  use saved <- result.try(
    answers.find(last.request_id) |> result.replace_error(storage.Unavailable),
  )
  case option.then(saved, models.overflow_bytes) {
    None -> {
      // An earlier owner of the turn binds the input of nobody else.
      use ours <- result.map(audit.reserved_by_claim(
        db,
        turn,
        billed,
        last.request_id,
      ))
      State(round, case ours {
        True -> Reserved
        False -> Fresh
      })
    }
    Some(_) if round >= agent_loop.context_retry_limit ->
      Ok(State(round, Exhausted))
    Some(bytes) -> {
      use published <- result.map(published(db, turn, later))
      case published {
        True -> State(round + 1, Smaller(bytes))
        False -> State(round + 1, Retell)
      }
    }
  }
}

fn generation(request: String) -> Result(Int, storage.Failure) {
  case string.split(request, "/") {
    [_, _, "compact-" <> suffix, ..] ->
      int.parse(suffix)
      |> result.replace_error(storage.Defect("invalid compact request"))
    _ -> Ok(0)
  }
}

/// Offline replay may omit a refusal only if the next input was sent.
pub fn replacement(request: String) -> option.Option(String) {
  case string.split(request, "/"), generation(request) {
    [turn, "model-" <> number, ..], Ok(round)
      if round < agent_loop.context_retry_limit
    -> Some(id(turn <> "/model-" <> number, round + 1))
    _, _ -> None
  }
}

/// A reservation alone is not progress. Resume an unpublished summary under
/// its original key, and only advance after the hub has committed its receipt.
fn published(
  db: pog.Connection,
  turn: String,
  later: List(usage.Attempt),
) -> Result(Bool, storage.Failure) {
  let summary =
    list.find_map(later, fn(attempt) {
      case string.split(attempt.request_id, "/") {
        [_, "summary-" <> cut, ..] | [_, "handoff-" <> cut, ..] ->
          Ok("summary-" <> cut)
        _ -> Error(Nil)
      }
    })
  case summary {
    Error(Nil) -> Ok(False)
    Ok("summary--" <> suffix) -> {
      use receipt <- result.map(sessions.find_summary(
        db,
        turn,
        "summary--" <> suffix,
      ))
      receipt != None
    }
    Ok(key) -> history.has_batch(db, turn, key)
  }
}

/// The external key cannot contain slashes. Only a durable refusal followed
/// by a committed cut authorizes a new compacted request, never a timeout.
pub fn authorize(
  db: pog.Connection,
  billed: String,
  request: String,
  input: String,
  send: fn(String) -> Response,
) -> Response {
  case string.split(request, "/") {
    [turn, "model-" <> suffix] ->
      case string.split_once(suffix, "-compact-") {
        Error(Nil) -> send(request)
        Ok(#(number, round)) -> {
          let denied = fn() { reply.problem("context_too_large", 409) }
          case int.parse(number), int.parse(round) {
            Ok(n), Ok(r)
              if n > 0 && r > 0 && r <= agent_loop.context_retry_limit
            -> {
              let base = turn <> "/model-" <> int.to_string(n)
              use <- bool.lazy_guard(
                request != base <> "-compact-" <> int.to_string(r),
                denied,
              )
              let key = id(base, r)
              case permitted(db, billed, turn, n, r, key, input) {
                Ok(True) -> send(key)
                Ok(False) -> denied()
                Error(storage.Unavailable) -> reply.problem("try_again", 503)
                Error(storage.Defect(detail))
                | Error(storage.Constraint(detail)) ->
                  reply.defect("context retry: " <> detail)
              }
            }
            _, _ -> denied()
          }
        }
      }
    _ -> send(request)
  }
}

fn permitted(
  db: pog.Connection,
  billed: String,
  turn: String,
  number: Int,
  round: Int,
  key: String,
  input: String,
) -> Result(Bool, storage.Failure) {
  // The original digest still binds an existing reservation.
  use reserved <- result.try(usage.has_reservation(db, key))
  use <- bool.guard(reserved, Ok(True))
  use count <- result.try(history.reply_count(db, turn))
  use <- bool.guard(count + 1 != number, Ok(False))
  use state <- result.map(current(db, billed, turn, number))
  case state.stage {
    Smaller(before) ->
      state.round == round && string.code_unit_size(input) < before
    Fresh | Reserved | Retell | Exhausted -> False
  }
}

/// A compacted input still answers the same request of the loop.
pub fn logical_id(base: String) -> String {
  case string.split_once(base, "/compact-") {
    Ok(#(original, _)) -> original
    Error(Nil) -> base
  }
}
