//// An administrator contains one written agent without changing its registry
//// record. All senders enter through message_intake. Existing work is fenced
//// with the same parent locks and Stop intent as a person's Stop.

import agent_fence.{type Decision, Decision}
import audit
import delegation
import gleam/bool
import gleam/dict
import gleam/list
import gleam/option.{None}
import gleam/order
import gleam/result
import gleam/set
import gleam/string
import gleam/time/timestamp
import hub/context.{type Context}
import hub/team_board/shared as board
import people
import pog
import registry
import rights
import skill_hub
import storage
import task_assignments
import trigger_wakes
import triggers
import turn_sessions

pub type Failure {
  UnknownAgent
  Conflict
  Failed(storage.Failure)
}

pub type Status {
  Status(
    quarantined: Bool,
    revision: Int,
    actor: String,
    reason: String,
    pending_stops: Int,
    cancelled: Int,
  )
}

pub fn status(
  context: Context,
  scope: String,
  name: String,
) -> Result(Status, Failure) {
  use current <- result.try(read(context.database, scope, name))
  report(context.database, current)
}

fn read(
  database: pog.Connection,
  scope: String,
  name: String,
) -> Result(Decision, Failure) {
  use current <- result.try(
    agent_fence.latest(database, scope, name) |> result.map_error(Failed),
  )
  // A release must still be possible after the record has disappeared.
  use <- bool.guard(current.revision > 0, Ok(current))
  case agent_fence.known(database, scope, name) {
    Ok(True) -> Ok(current)
    Ok(False) -> Error(UnknownAgent)
    Error(reason) -> Error(refused(reason))
  }
}

fn refused(reason: registry.Refusal) -> Failure {
  case reason {
    registry.Invalid(_) | registry.NotFound -> UnknownAgent
    registry.TryAgain -> Failed(storage.Unavailable)
    registry.Failed(detail) -> Failed(storage.Defect(detail))
    registry.DraftExists(..)
    | registry.ReviewBusy(..)
    | registry.VersionNotNext(..)
    | registry.WrongState(..)
    | registry.TextChanged
    | registry.LabelMoved -> Failed(storage.Defect(string.inspect(reason)))
  }
}

fn report(
  database: pog.Connection,
  decision: Decision,
) -> Result(Status, Failure) {
  use pending <- result.map(
    turn_sessions.pending_stops(database, decision.turns)
    |> result.map_error(Failed),
  )
  Status(
    decision.quarantined,
    decision.revision,
    decision.actor,
    decision.reason,
    pending,
    decision.cancelled,
  )
}

/// The prior revision is the request key. A delayed release can never undo
/// another quarantine. Only an exact retry returns the previous decision.
pub fn change(
  context: Context,
  scope: String,
  name: String,
  actor: String,
  reason: String,
  revision: Int,
  quarantine: Bool,
) -> Result(Status, Failure) {
  use tx <- storage.transaction(context.database, Failed)
  use _ <- result.try(
    agent_fence.lock(tx, scope, name) |> result.map_error(Failed),
  )
  use current <- result.try(read(tx, scope, name))
  use <- bool.lazy_guard(
    current.revision == revision + 1
      && current.quarantined == quarantine
      && current.actor == actor
      && current.reason == reason,
    fn() { report(tx, current) },
  )
  use <- bool.guard(
    current.revision != revision || current.quarantined == quarantine,
    Error(Conflict),
  )
  let next = revision + 1
  use #(turns, cancelled) <- result.try(contain(tx, scope, name, current))
  let decision = Decision(next, quarantine, actor, reason, turns, cancelled)
  use _ <- result.try(
    agent_fence.record(tx, scope, name, decision) |> result.map_error(Failed),
  )
  // The append-only decision holds the reason. The shared action log takes
  // identifiers and numbers only; the revision links the two records.
  let action = case quarantine {
    True -> "agent.quarantine"
    False -> "agent.release"
  }
  let facts =
    dict.from_list([
      #("name", audit.Code(name)),
      #("revision", audit.Number(next)),
    ])
  use _ <- result.try(
    audit.record_action(
      tx,
      audit.Action(audit.Person(actor), None, action, scope, audit.Done, facts),
    )
    |> result.map_error(Failed),
  )
  report(tx, decision)
}

fn contain(
  tx: pog.Connection,
  scope: String,
  name: String,
  current: Decision,
) -> Result(#(List(String), Int), Failure) {
  use candidates <- result.try(
    agent_fence.conversations(tx, scope, name) |> result.map_error(Failed),
  )
  use _ <- result.try(
    turn_sessions.lock_conversations(tx, candidates) |> result.map_error(Failed),
  )
  // Recheck idle choices after locking. A preselected card can already have
  // an owner and a choice but no session row until its first message.
  use choices <- result.try(
    skill_hub.chosen_agents(tx, candidates) |> result.map_error(refused),
  )
  let chosen =
    dict.filter(choices, fn(_, agent) {
      agent.scope == scope && agent.name == name
    })
  let ids = dict.keys(chosen)
  let target = scope <> "/" <> name
  // A split reserves its first attempt before it has a card or a choice.
  use parts <- result.try(
    delegation.bound_parts(tx, ids, target)
    |> result.map_error(Failed),
  )
  use _ <- result.try(case parts {
    [] -> Ok(Nil)
    _ -> {
      let attempts = list.map(parts, fn(part) { #(part.0, 1, part.1) })
      task_assignments.stop_attempts(tx, attempts) |> result.map_error(Failed)
    }
  })
  // A schedule can have been created while delivery was offline. Sweep on
  // release too, without clearing or reissuing any earlier Stop.
  use _ <- result.try(stop_automation(tx, ids))
  use <- bool.guard(
    current.quarantined,
    Ok(#(current.turns, current.cancelled)),
  )
  // A consultation runs under its parent's claim, without a target session.
  use expired <- result.try(
    delegation.expire_consultations(tx, target) |> result.map_error(Failed),
  )
  use <- bool.guard(ids == [], Ok(#([], expired)))
  use active <- result.try(
    turn_sessions.running(tx, ids) |> result.map_error(Failed),
  )
  // A correction can choose the *next* agent during a base turn.
  let turns =
    list.filter_map(active, fn(turn) {
      use agent <- result.try(dict.get(chosen, turn.session_id))
      case timestamp.compare(turn.opened, agent.chosen_at) {
        order.Lt -> Error(Nil)
        _ -> Ok(turn.turn_id)
      }
    })
  use cancelled <- result.map(
    turn_sessions.contain(tx, ids, turns) |> result.map_error(Failed),
  )
  #(turns, cancelled + expired)
}

fn stop_automation(
  tx: pog.Connection,
  ids: List(String),
) -> Result(Nil, Failure) {
  use <- bool.guard(ids == [], Ok(Nil))
  use _ <- result.try(
    trigger_wakes.stop_many(tx, ids) |> result.map_error(Failed),
  )
  use addresses <- result.try(
    rights.session_addresses(tx, ids, people.local_user.id)
    |> result.map_error(Failed),
  )
  use _ <- result.try(
    triggers.pause_conversations(tx, addresses) |> result.map_error(Failed),
  )
  stop_cards(tx, addresses) |> result.map_error(Failed)
}

/// Only the starter's conversation for this attempt identifies the agent.
/// A later lease of the same goal keeps the original conversation.
fn stop_cards(
  tx: pog.Connection,
  addresses: List(#(String, String, String)),
) -> Result(Nil, storage.Failure) {
  let targets =
    list.filter(addresses, fn(a) {
      string.starts_with(a.1, "team/") && string.starts_with(a.2, "task-")
    })
  use <- bool.guard(targets == [], Ok(Nil))
  let boards = list.map(targets, fn(a) { a.1 }) |> list.unique
  let chosen = set.from_list(targets)
  use candidates <- result.try(task_assignments.bound_attempts(
    tx,
    boards,
    board.agent,
  ))
  let stopped =
    list.filter_map(candidates, fn(row) {
      let worker = case row.worker_id {
        "" -> board.Agent(row.starter, row.claim_no)
        id -> board.worker_of(id, row.claim_no)
      }
      case worker {
        board.Person(_) -> Error(Nil)
        board.Agent(person, origin) -> {
          let name = board.conversation_name(origin, row.task_id)
          case set.contains(chosen, #(person, row.board_id, name)) {
            True -> Ok(#(row.task_id, origin, person))
            False -> Error(Nil)
          }
        }
      }
    })
  use <- bool.guard(stopped == [], Ok(Nil))
  task_assignments.stop_attempts(tx, stopped)
}
