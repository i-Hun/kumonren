//// What the next model request of a turn holds: the earlier exchanges of the
//// conversation and the working copy of the turn, within the input limit.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import history
import hub/answer
import hub/answer_note
import hub/context.{type Context}
import hub/context_retry
import hub/model_profile
import hub/unfinished
import models
import pog
import sessions
import storage
import usage

/// Less than this holds no message: the tools took the whole input.
const input_tokens_minimum = 8

/// `billed` is the turn whose limits the requests of `turn` count against.
/// A correction changes the input of a reserved reply or an unpublished
/// checkpoint. The caller holds the claim while it reads both journals.
pub fn pinned(
  transaction: pog.Connection,
  billed: String,
  turn: String,
) -> Result(Bool, storage.Failure) {
  use count <- result.try(history.reply_count(transaction, turn))
  let next = turn <> "/model-" <> int.to_string(count + 1)
  use attempts <- result.try(usage.attempts(transaction, billed, turn))
  use <- bool.guard(
    list.any(attempts, fn(attempt) { attempt.request_id == next }),
    Ok(True),
  )
  use saved <- result.try(models.has_answer(transaction, next))
  use <- bool.guard(saved, Ok(True))
  // Cuts advance strictly. Both paths publish under the same summary key;
  // retries have a slash suffix and always have a base reservation.
  let cut =
    list.fold(attempts, 0, fn(latest, attempt) {
      case string.split_once(attempt.request_id, "/") {
        Ok(#(_, "handoff-" <> suffix)) | Ok(#(_, "summary-" <> suffix)) ->
          case int.parse(suffix) {
            Ok(number) -> int.max(latest, number)
            Error(Nil) -> latest
          }
        _ -> latest
      }
    })
  use <- bool.guard(cut == 0, Ok(False))
  use published <- result.map(history.has_batch(
    transaction,
    turn,
    "summary-" <> int.to_string(cut),
  ))
  !published
}

/// How dense the newest request before reply `number + 1` was, as the provider
/// counted it: the request of reply `number` of the turn, or before the first
/// reply the last one of the turn before. Later answers do not count, so a plan
/// repeats after a restart.
fn density(
  context: Context,
  turn_id: String,
  number: Int,
) -> Result(Option(history.Density), storage.Failure) {
  use request <- result.try(case number {
    0 -> {
      use previous <- result.try(sessions.previous_turn(
        context.database,
        turn_id,
      ))
      case previous {
        None -> Ok(None)
        Some(turn) -> {
          use count <- result.map(history.reply_count(context.database, turn))
          Some(#(turn, count))
        }
      }
    }
    _ -> Ok(Some(#(turn_id, number)))
  })
  case request {
    None -> Ok(None)
    Some(#(turn, reply)) -> {
      use found <- result.map(models.last_input(
        context.database,
        turn <> "/model-" <> int.to_string(reply),
        models.name(context.route),
      ))
      option.map(found, fn(input) { history.Density(input.0, input.1) })
    }
  }
}

/// Previous turns can measure earlier exchanges, but not this turn's tools.
fn window(
  context: Context,
  turn_id: String,
  replies: Int,
  tools_bytes: Int,
) -> Result(#(Int, Option(history.Density)), storage.Failure) {
  use measured <- result.map(density(context, turn_id, replies))
  let tools = case replies {
    0 -> history.weigh_tools(tools_bytes, None)
    _ -> history.weigh_tools(tools_bytes, measured)
  }
  #(context.input_tokens - tools, measured)
}

/// Paid summaries use the same plan under a claim lock, with both stores on `tx`.
pub fn plan(
  context: Context,
  turn_id: String,
  tools_bytes: Int,
) -> Result(history.Context, history.Refusal) {
  use #(prepared, _, _) <- result.map(plan_with_limit(
    context,
    turn_id,
    tools_bytes,
    turn_id,
    None,
  ))
  prepared
}

/// The status line needs the same full input limit that sized the working copy.
pub fn plan_with_limit(
  context: Context,
  turn_id: String,
  tools_bytes: Int,
  billed: String,
  summary_input: Option(Int),
) -> Result(#(history.Context, Int, context_retry.State), history.Refusal) {
  use prior <- result.try(
    sessions.prior_exchanges(context.database, turn_id)
    |> result.map_error(refusal),
  )
  use exchanges <- result.try(unfinished.told(
    context.database,
    prior.unfinished,
    checked(prior.exchanges),
    context.input_tokens,
  ))
  use replies <- result.try(
    history.reply_count(context.database, turn_id) |> result.map_error(refusal),
  )
  use #(limit, density) <- result.try(
    window(context, turn_id, replies, tools_bytes) |> result.map_error(refusal),
  )
  let density = measured(density, replies, prior.unfinished, exchanges)
  use retry <- result.try(
    context_retry.current(context.database, billed, turn_id, replies + 1)
    |> result.map_error(refusal),
  )
  // Measured tools may weigh more than the estimate that let the turn start.
  use <- bool.lazy_guard(limit < input_tokens_minimum, fn() {
    let tools = context.input_tokens - limit
    Ok(#(history.TooLarge(tools, context.input_tokens, False), limit, retry))
  })
  let force = retry.stage == context_retry.Retell
  let within = fn(input_tokens) {
    history.prepare_context(
      context.history,
      turn_id:,
      summary: prior.summary,
      said: prior.said,
      exchanges:,
      input_tokens:,
      full_tokens: limit,
      force:,
      compact: prior.compact,
      result_bytes: result_bytes(context),
      image_tokens: models.image_tokens(context.route),
      density:,
      summary_input:,
    )
  }
  use <- bool.lazy_guard(force, fn() {
    use prepared <- result.map(within(limit))
    #(prepared, limit, retry)
  })
  // The configured input already excludes the maximum output. Leave room
  // for another batch, the previous status line and the handoff as well.
  case
    models.cacheable(context.route)
    && context.model_profile == model_profile.Free
    && limit >= 4096
  {
    True ->
      case within(limit * 2 / 3) {
        Ok(history.Summarize(through:, ..)) as early if through > 0 -> early
        Ok(history.Ready(..)) as ready -> ready
        Ok(history.TooLarge(..)) | Ok(history.Summarize(..)) -> within(limit)
        Error(reason) -> Error(reason)
      }
    False -> model_profile.plan(context.model_profile, limit, within)
  }
  |> result.map(fn(prepared) { #(prepared, limit, retry) })
}

pub type Snapshots {
  Snapshots(
    previous: List(history.Message),
    used: Int,
    limit: Int,
    full: List(history.Message),
  )
}

/// Rebuild the paid request with the measurements available before its reply,
/// and the current copy with those available since.
pub fn snapshots(
  context: Context,
  turn_id: String,
  number: Int,
  tools_bytes: Int,
  before: List(history.Recorded),
  events: List(history.Recorded),
) -> Result(Option(Snapshots), storage.Failure) {
  use #(limit, earlier) <- result.try(window(
    context,
    turn_id,
    number - 1,
    tools_bytes,
  ))
  use #(now, latest) <- result.try(window(context, turn_id, number, tools_bytes))
  use past <- result.try(sessions.prior_exchanges(context.database, turn_id))
  use exchanges <- result.map(
    unfinished.told(
      context.database,
      past.unfinished,
      checked(past.exchanges),
      context.input_tokens,
    )
    |> result.map_error(fn(refusal) {
      case refusal {
        history.TryAgain -> storage.Unavailable
        history.InvalidTurnId
        | history.InvalidRequestKey
        | history.InvalidToolCall
        | history.EmptySummary
        | history.InvalidNumber
        | history.EventTooLarge(_)
        | history.EmptyText
        | history.NullCharacter
        | history.RequestKeyReused
        | history.CallsOpen
        | history.UnknownCall
        | history.CallStartedBefore
        | history.CallNotStarted
        | history.UnsafeCut
        | history.UnknownResult
        | history.Failed(_) -> storage.Defect(string.inspect(refusal))
      }
    }),
  )
  let earlier = measured(earlier, number - 1, past.unfinished, exchanges)
  let latest = measured(latest, number, past.unfinished, exchanges)
  let project = fn(rows, limit, density) {
    history.snapshot(
      rows,
      past.summary,
      past.said,
      exchanges,
      limit,
      result_bytes(context),
      models.image_tokens(context.route),
      density,
    )
  }
  case project(before, limit, earlier), project(events, now, latest) {
    Ok(#(previous, used)), Ok(#(full, _)) ->
      Some(Snapshots(previous, used, limit, full))
    _, _ -> None
  }
}

/// Before the first reply of a turn, the last measured request is that of the
/// last done turn. Turns that ended without an answer since were never counted
/// by a provider, so nothing is taken as measured then.
fn measured(
  density: Option(history.Density),
  replies: Int,
  unfinished: List(#(Int, String, String)),
  exchanges: List(#(Int, List(String), String)),
) -> Option(history.Density) {
  let newest = list.last(exchanges)
  case
    replies == 0
    && list.any(unfinished, fn(one) {
      result.map(newest, fn(last) { last.0 == one.0 }) == Ok(True)
    })
  {
    True -> None
    False -> density
  }
}

pub fn checked(
  exchanges: List(#(Int, List(String), String)),
) -> List(#(Int, List(String), String)) {
  list.map(exchanges, fn(exchange) {
    let #(sequence, question, stored) = exchange
    let original = answer_note.original(stored)
    // A comparison is itself structured content with checked citations.
    let text = answer.personal(original) |> result.unwrap(original)
    #(sequence, question, text)
  })
}

/// The longest tool result that the model sees in full.
pub fn result_bytes(context: Context) -> Int {
  model_profile.result_bytes(context.model_profile, context.input_tokens)
}

/// A failure of the database in the words of the history.
pub fn refusal(failure: storage.Failure) -> history.Refusal {
  case failure {
    storage.Unavailable -> history.TryAgain
    storage.Constraint(name:) -> history.Failed("constraint " <> name)
    storage.Defect(detail:) -> history.Failed(detail)
  }
}
