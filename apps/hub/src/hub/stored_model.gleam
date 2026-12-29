//// A conversation predating model selection can be recovered only from the
//// hub's own records, never from today's catalogue or a new request.

import audit
import gleam/dict
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import history
import hub/replay/input
import pog
import sessions
import storage

pub fn read(
  database: pog.Connection,
  session_id: String,
) -> Result(Option(String), sessions.Refusal) {
  use <- with_turns(database, session_id)
  use entries <- result.map(sessions.read_session(
    sessions.postgres_turns(database),
    session_id:,
  ))
  list.map(entries, fn(entry) { entry.turn }) |> option.values
}

pub fn with_turns(
  database: pog.Connection,
  session_id: String,
  load: fn() -> Result(List(sessions.Turn), sessions.Refusal),
) -> Result(Option(String), sessions.Refusal) {
  use stored <- result.try(sessions.session_model(database, session_id:))
  case stored {
    Some(_) -> Ok(stored)
    None -> {
      use turns <- result.try(load())
      recover(database, session_id, turns)
    }
  }
}

/// `bind_model` locks and returns the winner even if another hub recovered it
/// first. A removed name is still the right name to show in history.
fn recover(
  database: pog.Connection,
  session_id: String,
  turns: List(sessions.Turn),
) -> Result(Option(String), sessions.Refusal) {
  use evidence <- result.try(
    list.try_fold(turns, Unknown, fn(found, turn) {
      case found {
        Conflicting -> Ok(Conflicting)
        Unknown | Known(_) -> of_turn(database, turn.turn_id, found)
      }
    }),
  )
  case evidence {
    Unknown | Conflicting -> Ok(None)
    Known(model) ->
      sessions.bind_model(database, session_id:, model:) |> result.map(Some)
  }
}

type Evidence {
  Unknown
  Known(String)
  Conflicting
}

fn add(found: Evidence, name: String) -> Evidence {
  case found {
    Unknown -> Known(name)
    Known(previous) if previous == name -> found
    Known(_) | Conflicting -> Conflicting
  }
}

/// The hub checked the opening against the signed grant when it was written.
/// Reservations also cover turns from before the replay journal existed.
fn of_turn(
  database: pog.Connection,
  turn_id: String,
  found: Evidence,
) -> Result(Evidence, sessions.Refusal) {
  use opening <- result.try(
    history.opening(database, turn_id:)
    |> result.map_error(fn(reason) {
      case reason == history.TryAgain {
        True -> sessions.TryAgain
        False -> sessions.StoreDefect("opening: " <> string.inspect(reason))
      }
    }),
  )
  let found = case opening {
    None -> found
    Some(text) ->
      case input.read(text) {
        Ok(input.Opening(model:, ..)) -> add(found, model)
        Ok(input.Completion(..)) | Ok(input.Reports(_)) | Ok(input.Record) ->
          found
        Error(_) -> Conflicting
      }
  }
  use events <- result.map(
    audit.events(database, turn_id)
    |> result.map_error(fn(failure) {
      case failure {
        storage.Unavailable -> sessions.TryAgain
        storage.Constraint(name) -> sessions.StoreDefect(name)
        storage.Defect(detail) -> sessions.StoreDefect(detail)
      }
    }),
  )
  let prefix = turn_id <> "/"
  list.fold(events, found, fn(found, item) {
    case item.event.kind {
      "usage.reserved" -> reservation(item.event, prefix, found)
      _ -> found
    }
  })
}

/// An executor's requests count against its lead but belong to a different
/// conversation. Only the turn's own requests identify its model.
fn reservation(
  event: audit.Event,
  prefix: String,
  found: Evidence,
) -> Evidence {
  case dict.get(event.facts, "request_id") {
    Error(_) | Ok(audit.Number(_)) -> Conflicting
    Ok(audit.Code(id)) ->
      case string.starts_with(id, prefix) {
        False -> found
        True ->
          case dict.get(event.facts, "route") {
            Ok(audit.Code("")) | Ok(audit.Number(_)) | Error(_) -> Conflicting
            Ok(audit.Code(name)) -> add(found, name)
          }
      }
  }
}
