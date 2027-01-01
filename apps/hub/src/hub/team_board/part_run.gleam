//// The executor behind a card that is a part of a split. After a
//// resume it no longer works on the opening of the card.

import delegation
import gleam/bool
import gleam/dict
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/message_intake
import sessions
import task_goals
import task_personal
import wisp

/// The split starts the first claim, and a resume keeps it as the origin. A
/// later claim is a run of the owner's own, outside the split.
const split_origin = 1

/// Whether this run of a card is that of a split.
pub fn of_split(
  context: Context,
  task_id: String,
  origin: Int,
  wrap: fn(sessions.Refusal) -> e,
) -> Result(Bool, e) {
  use <- bool.guard(origin != split_origin, Ok(False))
  session(context, task_id, wrap) |> result.map(option.is_some)
}

/// The cards that the periodic pass may start. Its split starts a part, and
/// once its owner answered it, the card goes on as any other: the run of the
/// owner takes the agent of the part. An unread card waits.
pub fn ordinary(
  context: Context,
  found: List(task_personal.Candidate),
) -> List(task_personal.Candidate) {
  let owned = fn(card: task_personal.Candidate) {
    card.returned || card.status == "running" && card.claim_no > split_origin
  }
  let others =
    list.filter(found, fn(card) { !owned(card) })
    |> list.map(fn(card) { card.task_id })
  use <- bool.guard(others == [], found)
  case delegation.leads(context.database, others) {
    Ok(parts) ->
      list.filter(found, fn(card) {
        owned(card) || !dict.has_key(parts, card.task_id)
      })
    Error(failure) -> {
      wisp.log_warning("part cards not read: " <> string.inspect(failure))
      list.filter(found, owned)
    }
  }
}

/// The conversation of the executor, none for an ordinary card.
fn session(
  context: Context,
  task_id: String,
  wrap: fn(sessions.Refusal) -> e,
) -> Result(Option(String), e) {
  delegation.part_session(context.database, task_id)
  |> result.map_error(fn(error) { wrap(message_intake.failed(error)) })
}

/// The turn that continues the work, none before the first resume.
pub fn attempt(
  context: Context,
  session_id: String,
  wrap: fn(sessions.Refusal) -> e,
) -> Result(Option(String), e) {
  delegation.current(context.database, session_id)
  |> result.map_error(fn(error) { wrap(message_intake.failed(error)) })
}

pub fn resumed(
  context: Context,
  task_id: String,
  origin: Int,
  wrap: fn(sessions.Refusal) -> e,
) -> Result(Option(#(String, String)), e) {
  use <- bool.guard(origin != split_origin, Ok(None))
  use found <- result.try(session(context, task_id, wrap))
  case found {
    None -> Ok(None)
    Some(session_id) -> {
      use turn <- result.map(attempt(context, session_id, wrap))
      option.map(turn, fn(id) { #(session_id, id) })
    }
  }
}

/// The turn of this id. Session entries, unlike the stored turn state,
/// distinguish a held question or approval from running work.
pub fn work(
  context: Context,
  session_id: String,
  id: String,
  wrap: fn(sessions.Refusal) -> e,
) -> Result(Option(#(String, sessions.Turn, List(task_goals.Cycle))), e) {
  case sessions.read_session(context.turns, session_id:) {
    Ok(entries) ->
      Ok(
        list.find_map(entries, fn(entry) {
          case entry.turn {
            Some(turn) if turn.turn_id == id -> Ok(#(session_id, turn, []))
            Some(_) | None -> Error(Nil)
          }
        })
        |> option.from_result,
      )
    Error(refusal) ->
      case refusal == sessions.UnknownSession {
        True -> Ok(None)
        False -> Error(wrap(refusal))
      }
  }
}
