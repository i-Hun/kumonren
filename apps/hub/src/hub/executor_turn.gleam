//// A session address is not authority to treat a person's follow-up as work.
//// Prove the board opening or an explicit, committed continuation.

import delegation.{type Part}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/team_board/shared
import pog
import session_task
import sessions
import storage

pub fn opening(
  db: pog.Connection,
  part: Part,
) -> Result(Option(String), storage.Failure) {
  session_task.executor_opening(
    db,
    part.session_id,
    shared.conversation_name(1, part.task_id),
  )
}

/// Before dispatch, the reserved turn id is already stable across retries.
pub fn initial(
  db: pog.Connection,
  part: Part,
) -> Result(Option(String), storage.Failure) {
  use reserved <- result.try(delegation.initial(db, part.session_id))
  case reserved {
    None -> opening(db, part)
    Some(_) -> Ok(reserved)
  }
}

pub fn handles(
  db: pog.Connection,
  parts: List(Part),
) -> Result(json.Json, storage.Failure) {
  use rows <- result.map(
    list.try_map(parts, fn(part) {
      use id <- result.map(initial(db, part))
      json.object([
        #("handle", json.string(part.task_id)),
        #("attempt", json.nullable(id, json.string)),
        #("title", json.string(part.title)),
      ])
    }),
  )
  json.preprocessed_array(rows)
}

pub fn current(
  db: pog.Connection,
  part: Part,
) -> Result(Option(String), storage.Failure) {
  use latest <- result.try(delegation.current(db, part.session_id))
  case latest {
    Some(_) -> Ok(latest)
    None -> opening(db, part)
  }
}

/// Take state and timing together, leaving authorization to the caller.
pub fn observations(
  db: pog.Connection,
  split: delegation.Split,
) -> Result(List(session_task.ExecutorObservation), storage.Failure) {
  let parts = split.parts
  use latest <- result.try(delegation.current_attempts(
    db,
    list.map(parts, fn(part) { part.session_id }),
  ))
  let addresses =
    list.zip(parts, latest)
    |> list.map(fn(address) {
      let #(part, current) = address
      let key = case current {
        "" -> shared.conversation_name(1, part.task_id)
        _ -> ""
      }
      #(part.session_id, key, current)
    })
  session_task.executor_observations(db, addresses, split.deadline)
}

pub fn belongs(
  db: pog.Connection,
  group: delegation.Split,
  session: String,
  turn: String,
) -> Result(Bool, storage.Failure) {
  case list.find(group.parts, fn(p) { p.session_id == session }) {
    Error(Nil) -> Error(storage.Defect("missing executor part"))
    Ok(part) -> {
      use latest <- result.try(current(db, part))
      case latest == Some(turn) {
        True -> Ok(True)
        False -> {
          use previous <- result.map(delegation.previous(db, session))
          list.contains(previous, turn)
        }
      }
    }
  }
}

pub fn read(
  db: pog.Connection,
  part: Part,
) -> Result(Option(sessions.Turn), storage.Failure) {
  use id <- result.try(current(db, part))
  case id {
    None -> Ok(None)
    Some(turn) ->
      case sessions.read_turn(db, turn) {
        Ok(state) -> Ok(Some(sessions.Turn(turn, state)))
        Error(reason) ->
          case reason == sessions.TryAgain {
            True -> Error(storage.Unavailable)
            False ->
              Error(storage.Defect(
                "executor turn not readable: " <> string.inspect(reason),
              ))
          }
      }
  }
}
