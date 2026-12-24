//// Whether a turn is the part of a split (ADR-0072), and whether it may work
//// now. Only the first turn of the conversation of an executor is a part: what
//// the person writes there later is an ordinary turn.

import delegation
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import sessions
import storage
import wisp

/// The split that the conversation of an executor works for. An `Error` says
/// that nobody knows now.
pub fn split_of(
  context: Context,
  session_id: String,
) -> Result(Option(delegation.Split), Nil) {
  delegation.of_part(context.db, session_id) |> result.map_error(log)
}

pub fn log(failure: storage.Failure) -> Nil {
  case failure {
    storage.Unavailable -> Nil
    storage.Constraint(detail) | storage.Defect(detail) ->
      wisp.log_error("delegation: " <> detail)
  }
}

/// The first turn of a conversation.
pub fn first_turn(
  context: Context,
  session_id: String,
) -> Result(Option(sessions.Turn), Nil) {
  use entries <- result.map(entries(context, session_id))
  list.find_map(entries, fn(entry) { option.to_result(entry.turn, Nil) })
  |> option.from_result
}

fn entries(
  context: Context,
  session_id: String,
) -> Result(List(sessions.Entry), Nil) {
  case sessions.read_session(context.turns, session_id:) {
    Ok(entries) -> Ok(entries)
    Error(refusal) ->
      case refusal == sessions.UnknownSession {
        True -> Ok([])
        False -> {
          let what = string.inspect(refusal)
          wisp.log_warning("split: a session not read: " <> what)
          Error(Nil)
        }
      }
  }
}

/// The split of which this turn is a part.
pub fn part_of(
  context: Context,
  session_id: String,
  turn_id: String,
) -> Result(Option(delegation.Split), Nil) {
  use split <- result.try(split_of(context, session_id))
  case split {
    None -> Ok(None)
    Some(split) -> {
      use first <- result.map(first_turn(context, session_id))
      case first {
        Some(turn) if turn.turn_id == turn_id -> Some(split)
        Some(_) | None -> None
      }
    }
  }
}

/// The turn that split the work, with its state.
pub fn lead_turn(
  context: Context,
  split: delegation.Split,
) -> Result(Option(sessions.Turn), Nil) {
  use entries <- result.map(entries(context, split.lead_session_id))
  list.find_map(entries, fn(entry) {
    case entry.turn {
      Some(turn) if turn.turn_id == split.lead_turn_id -> Ok(turn)
      Some(_) | None -> Error(Nil)
    }
  })
  |> option.from_result
}

/// A part works only while the turn that split the work is live, the split is
/// open and its deadline has not passed.
pub fn may_work(
  context: Context,
  split: delegation.Split,
) -> Result(Bool, Nil) {
  case split.closed || split.expired {
    True -> Ok(False)
    False -> {
      use lead <- result.map(lead_turn(context, split))
      case lead {
        Some(turn) ->
          case turn.state {
            sessions.Running | sessions.Waiting -> True
            sessions.Stopping
            | sessions.Stopped
            | sessions.Done(..)
            | sessions.Failed(..) -> False
          }
        None -> False
      }
    }
  }
}

/// The turn whose limits a paid request of this turn counts against: the one
/// that split the work, or itself.
pub fn billed_turn(
  context: Context,
  session_id: String,
  turn_id: String,
) -> Result(String, Nil) {
  use split <- result.map(part_of(context, session_id, turn_id))
  case split {
    Some(split) -> split.lead_turn_id
    None -> turn_id
  }
}
