//// A spare is a separate paid request, not a change of the conversation's
//// model. Read the route from the reservation, never from the engine.

import audit
import delegation
import gleam/bool
import gleam/dict
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/executor_turn
import hub/steps
import model_routes
import pog
import storage

pub type Invalid {
  MissingRoute
  OtherModel
}

/// All explicitly bound executor attempts spend on the lead. Their journals have no
/// sends. Resolve that journal only when needed, even after the split closes.
pub fn journal(
  database: pog.Connection,
  turn: String,
) -> Result(List(audit.Recorded), storage.Failure) {
  use events <- result.try(audit.events(database, turn))
  case list.any(events, fn(row) { row.event.kind == "usage.sent" }) {
    True -> Ok(events)
    False -> billed(database, turn, events, [])
  }
}

/// Unlike replay, recovery needs dispatches from both sides of an upgrade.
/// A settled local send must not hide a later send billed to the lead.
pub fn dispatch_journal(
  database: pog.Connection,
  turn: String,
) -> Result(List(audit.Recorded), storage.Failure) {
  use events <- result.try(audit.events(database, turn))
  let local =
    list.filter(events, fn(row) {
      list.contains(
        ["usage.sent", "usage.settled", "usage.refused"],
        row.event.kind,
      )
    })
  billed(database, turn, events, local)
}

fn billed(
  database: pog.Connection,
  turn: String,
  events: List(audit.Recorded),
  local: List(audit.Recorded),
) -> Result(List(audit.Recorded), storage.Failure) {
  case events {
    [first, ..] if first.event.kind == "turn.opened" ->
      case
        dict.get(first.event.facts, "message_sequence"),
        steps.code(first.event, "session_id")
      {
        Ok(audit.Number(_)), Some(session) -> {
          use split <- result.try(delegation.of_part(database, session))
          case split {
            None -> Ok(events)
            Some(split) -> {
              use bound <- result.try(executor_turn.belongs(
                database,
                split,
                session,
                turn,
              ))
              case bound {
                False -> Ok(events)
                True -> {
                  use paid <- result.map(audit.events(
                    database,
                    split.lead_turn_id,
                  ))
                  list.append(local, paid)
                }
              }
            }
          }
        }
        Ok(audit.Number(_)), None | Ok(audit.Code(_)), _ | Error(Nil), _ ->
          Ok(events)
      }
    _ -> Ok(events)
  }
}

/// Keep malformed sends for replay to reject. A request owned by another
/// turn, even if charged here, must not advance this turn's loop.
pub fn sends(
  events: List(audit.Recorded),
  turn: String,
) -> List(audit.Recorded) {
  list.filter(events, fn(row) {
    row.event.kind == "usage.sent"
    && case steps.code(row.event, "request_id") {
      None -> True
      Some(id) ->
        case string.split_once(id, "/") {
          // A consultation belongs to the payer, not a split executor.
          Ok(#("consult", _)) -> row.event.turn_id == turn
          Ok(#(owner, _)) -> owner == turn
          Error(Nil) -> True
        }
    }
  })
}

fn route(events: List(audit.Recorded), id: String) -> Option(String) {
  use row <- option.then(
    list.find(events, fn(row) {
      row.event.kind == "usage.reserved"
      && steps.code(row.event, "request_id") == Some(id)
    })
    |> option.from_result,
  )
  steps.code(row.event, "route")
}

/// The backups that answered in a turn: a spare or another model of a chain.
pub type Backups {
  Backups(
    /// The one that made the last reply so far, if any did.
    last: Option(String),
    /// Those that made only an earlier step, each once.
    steps: List(String),
  )
}

/// Only the last send of each reply can have made it. Summaries, the judge and
/// requests billed to this turn by split executors are no replies of it.
pub fn backups(
  events: List(audit.Recorded),
  turn: String,
) -> Result(Backups, Invalid) {
  // The newest reply first, each with its last send.
  let replies =
    list.fold(events, [], fn(found, row) {
      case row.event.kind, steps.code(row.event, "request_id") {
        "usage.sent", Some(id) ->
          case string.split(id, "/") {
            [owner, "model-" <> number, ..] if owner == turn ->
              case found {
                [#(before, _), ..rest] if before == number -> [
                  #(number, id),
                  ..rest
                ]
                _ -> [#(number, id), ..found]
              }
            _ -> found
          }
        _, _ -> found
      }
    })
  // A completed turn has passed the hub's model check. The reservation names
  // the answer even if missing token counts left the charge held.
  use names <- result.map(
    list.try_map(replies, fn(reply) {
      case model_routes.backup_of(reply.1) {
        None -> Ok(None)
        Some(_) ->
          route(events, reply.1)
          |> option.to_result(MissingRoute)
          |> result.map(Some)
      }
    }),
  )
  case names {
    [] -> Backups(None, [])
    [last, ..before] -> {
      let steps =
        list.reverse(before)
        |> option.values
        |> list.unique
        |> list.filter(fn(name) { Some(name) != last })
      Backups(last:, steps:)
    }
  }
}

/// The lines for the person about the models that stood in.
pub fn lines(backups: Backups) -> List(String) {
  let last = option.map(backups.last, fn(name) { [line(name)] })
  list.append(option.unwrap(last, []), list.map(backups.steps, step_line))
}

const suffix = " (spare model)."

/// The search for conversations knows these lines by their end.
pub fn line(name: String) -> String {
  "Answered by " <> name <> suffix
}

pub fn step_line(name: String) -> String {
  "A step of this answer was made by " <> name <> suffix
}

/// What a line of `lines` says.
pub type Told {
  Answer(model: String)
  Step(model: String)
}

pub fn told(line: String) -> Option(Told) {
  use <- bool.guard(!string.ends_with(line, suffix), None)
  let name = string.drop_end(line, string.length(suffix))
  case name {
    "Answered by " <> model -> Some(Answer(model))
    "A step of this answer was made by " <> model -> Some(Step(model))
    _ -> None
  }
}

/// The primary of a chain that was skipped before its first send.
pub fn passed_over(db: pog.Connection, request: String) -> Option(String) {
  use skips <- option.then(
    model_routes.skips(db, [request]) |> option.from_result,
  )
  list.find(skips, fn(skip) { skip.position == 0 })
  |> result.map(fn(skip) { skip.route })
  |> option.from_result
}

/// Bind both sides of the switch before matching the logical request to
/// the primary named in the opening of the journal.
pub fn primary(
  events: List(audit.Recorded),
  ids: #(String, String),
  passed_over: Option(String),
  saved: #(String, String),
) -> Result(String, Invalid) {
  let #(base, answered) = ids
  let #(saved_route, actual) = saved
  // A route passed over before its first send left no reservation.
  let first = option.or(route(events, base), passed_over)
  use <- bool.guard(
    model_routes.backup_of(answered) != Some(base),
    Error(OtherModel),
  )
  case first, route(events, answered) {
    Some(primary), Some(expected)
      if primary != expected && expected == saved_route && expected == actual
    -> Ok(primary)
    _, _ -> Error(OtherModel)
  }
}
