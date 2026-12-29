//// The final gateway decision shares the transaction of the one-use yes.
//// A later claim (even by the same session) advances the binding version.

import approvals
import change_github
import gleam/bool
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/mcp/caller
import hub/personal_work
import hub/send_record
import hub/tasks_api
import identity
import mcp_calls
import pog
import session_activity
import storage
import task_changes.{type Binding}
import task_threads
import tasks

pub const pending = "{\"pending\":true}"

pub fn intent(turn: String, version: Int) -> String {
  json.object([
    #("pending", json.bool(True)),
    #("turn", json.string(turn)),
    #("version", json.int(version)),
  ])
  |> json.to_string
}

/// Never give a reader another turn's dispatch capability. Legacy pending
/// records still permit readback, but cannot authorize a send.
pub fn visible(state: String) -> String {
  case string.starts_with(state, "{\"pending\":true,") {
    True -> pending
    False -> state
  }
}

pub fn canonical(
  change: Binding,
) -> Result(#(String, String, String), change_github.Problem) {
  use pin <- result.try(change_github.pin(change.task, change.operation))
  use <- bool.guard(pin.pull != 0, Error(change_github.InvalidPin))
  let plan = change_github.plan(pin)
  let #(id, lines) =
    change_github.publication(change.task, change.operation, plan)
  Ok(#(id, lines, plan.create))
}

/// The plan cursor also parses the number: aliases such as /05 must never
/// escape the guard or acquire a second send record.
pub fn final(id: String) -> Bool {
  case id {
    "change-" <> suffix ->
      case string.split_once(suffix, "/") {
        Ok(#(digest, step)) ->
          string.code_unit_size(digest) == 64 && int.parse(step) == Ok(5)
        Error(_) -> False
      }
    _ -> False
  }
}

/// A later turn of the same session may use a different model. It can
/// reconcile an earlier dispatch, but cannot publish for that attempt.
pub fn owns(change: Binding, grant: identity.Grant) -> Bool {
  change.worker == personal_work.worker_of(grant.session_id)
  && change.model == Some(grant.model)
}

/// The server's tool that the plan of every change ends with.
const create_tool = "forge/create_pull_request"

/// The standing card whose own attempt this turn is. Its opening is automated,
/// so the card's receipt, not the author of the message, says who it is.
pub fn attempt(
  db: pog.Connection,
  grant: identity.Grant,
  person: String,
) -> Result(Option(Binding), task_changes.Failure) {
  task_changes.of_attempt(
    db,
    tasks_api.board_of(person),
    grant.session_id,
    grant.turn_id,
  )
}

/// Whether the attempt of a standing card may still publish: the model of its
/// claim, and no automated correction but the owner's own comments on the card.
pub fn holds(
  db: pog.Connection,
  change: Binding,
  grant: identity.Grant,
  owner: String,
) -> Result(Bool, storage.Failure) {
  use <- bool.guard(change.model != Some(grant.model), Ok(False))
  // Corrections first: the address of a comment is committed with its message.
  use corrections <- result.try(session_activity.corrections(db, grant.turn_id))
  use <- bool.guard(corrections == [], Ok(True))
  use comments <- result.map(
    task_threads.comment_addresses(db, change.task, owner)
    |> result.map_error(unread),
  )
  list.all(corrections, list.contains(comments, _))
}

fn unread(refusal: tasks.Refusal) -> storage.Failure {
  case refusal {
    tasks.TryAgain -> storage.Unavailable
    tasks.Failed(detail) -> storage.Defect(detail)
    tasks.Invalid(_)
    | tasks.IdReused
    | tasks.Cycle
    | tasks.NotAllowed
    | tasks.StaleClaim
    | tasks.UnknownTask
    | tasks.ClaimKeyReused -> storage.Defect("comment addresses refused")
  }
}

pub fn authorize(
  tx: pog.Connection,
  grant: identity.Grant,
  person: String,
  id: String,
  tool: String,
  arguments: String,
) -> Result(Nil, approvals.Refusal) {
  // Only these two can open a change's pull request.
  use <- bool.guard(!final(id) && tool != create_tool, Ok(Nil))
  use card <- result.try(
    task_changes.lock_attempt(
      tx,
      tasks_api.board_of(person),
      grant.session_id,
      grant.turn_id,
    )
    |> result.map_error(refusal),
  )
  // A standing card's attempt opens its pull request through the plan alone.
  use <- bool.guard(!final(id) && card == None, Ok(Nil))
  use <- bool.guard(
    !final(id)
      || !list.contains(grant.tools, caller.call_tool)
      || !list.contains(grant.tools, caller.call_tools),
    Error(approvals.Denied),
  )
  use change <- result.try(case card {
    Some(change) -> {
      use held <- result.try(
        holds(tx, change, grant, person)
        |> result.map_error(send_record.unavailable),
      )
      use <- bool.guard(!held, Error(approvals.Denied))
      Ok(change)
    }
    None -> {
      use interactive <- result.try(
        session_activity.interactive(tx, grant.turn_id)
        |> result.map_error(send_record.unavailable),
      )
      use <- bool.guard(!interactive, Error(approvals.Denied))
      use change <- result.try(
        task_changes.lock_current(tx, tasks_api.board_of(person))
        |> result.map_error(refusal),
      )
      use <- bool.guard(!owns(change, grant), Error(approvals.Denied))
      Ok(change)
    }
  })
  use <- bool.guard(
    change.state != intent(grant.turn_id, change.version),
    Error(approvals.Denied),
  )
  use #(plan, _, create) <- result.try(
    canonical(change) |> result.replace_error(approvals.Denied),
  )
  case
    id == plan <> "/5" && mcp_calls.read_call(create) == Ok(#(tool, arguments))
  {
    True -> Ok(Nil)
    False -> Error(approvals.Denied)
  }
}

fn refusal(error: task_changes.Failure) -> approvals.Refusal {
  case error {
    task_changes.Unavailable -> approvals.TryAgain
    task_changes.Conflict -> approvals.Denied
    task_changes.Broken -> approvals.Failed("task binding unreadable")
  }
}
