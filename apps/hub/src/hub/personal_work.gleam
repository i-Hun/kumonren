//// Short plans run inside an existing conversation. Assigned cards have their
//// own lifecycle: a chat can inspect them, but cannot claim or finish them.

import audit
import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import hub/attempt_history
import hub/card_model
import hub/context.{type Context}
import hub/model_receipt
import hub/model_setting
import hub/task_answer.{
  type Problem, AlreadyRunning, Refused, Turn, UnfinishedParts, WrongChat,
}
import hub/task_delivery
import hub/team_board/shared
import identity
import pog
import sessions
import storage
import task_assignments
import task_comments
import task_personal
import task_plans
import task_threads
import tasks

pub type Call {
  Call(
    context: Context,
    grant: identity.Grant,
    key: String,
    board: String,
    chat_model: String,
    tx: pog.Connection,
    store: tasks.Store,
  )
}

/// Lock the live turn before any card. A competing choice and a claim are
/// serialized by the card lock; a mismatched claim rolls back before delivery.
pub fn run(
  context: Context,
  grant: identity.Grant,
  key: String,
  board: String,
  work: fn(Call) -> Result(a, Problem),
) -> Result(a, Problem) {
  use tx <- storage.transaction(context.database, fn(error) {
    Refused(task_delivery.failed(error))
  })
  use _ <- result.try(
    sessions.lock_claim(tx, grant.session_id, grant.turn_id, grant.claim_number)
    |> result.map_error(Turn),
  )
  use stored <- result.try(
    sessions.session_model(tx, grant.session_id) |> result.map_error(Turn),
  )
  use chat_model <- result.try(
    card_model.require(context, stored) |> result.map_error(Turn),
  )
  use <- bool.guard(chat_model != grant.model, Error(WrongChat))
  use _ <- result.try(primary(tx, context, grant))
  work(Call(
    context,
    grant,
    key,
    board,
    chat_model,
    tx,
    tasks.postgres_recorded(tx, audit.Engine),
  ))
}

/// Before the first binding even a turn with the right grant can have just
/// received tool calls from its spare. Consult the hub's own receipt.
fn primary(
  tx: pog.Connection,
  context: Context,
  grant: identity.Grant,
) -> Result(Nil, Problem) {
  case model_setting.spare_for(context.additional_models, grant.model) {
    None -> Ok(Nil)
    Some(_) -> {
      use events <- result.try(
        audit.events(tx, grant.turn_id)
        |> result.map_error(fn(error) { Refused(task_delivery.failed(error)) }),
      )
      case model_receipt.backups(events, grant.turn_id) {
        Ok(model_receipt.Backups(last: None, ..)) -> Ok(Nil)
        Ok(model_receipt.Backups(last: Some(_), ..)) -> Error(WrongChat)
        Error(_) -> Error(Refused(tasks.Failed("missing model reservation")))
      }
    }
  }
}

/// The same call of the same turn gives the same id, on any hub.
pub fn derived(call: Call, prefix: String, parts: List(String)) -> String {
  prefix <> "-" <> shared.digest([call.grant.turn_id, call.key, ..parts])
}

pub fn get(call: Call, task_id: String) -> Result(tasks.Task, Problem) {
  tasks.get(call.store, call.board, task_id) |> task_answer.refusable
}

/// A plan action must not race an assignment or free a waiting agent card by
/// unlinking it. Keep both locks until all of the action's changes commit.
pub fn lock_plan(call: Call, task: String) -> Result(Nil, Problem) {
  task_personal.lock_plan(call.tx, call.board, task) |> task_answer.refusable
}

/// Holds the board and the card, also an assigned one, until the call ends.
pub fn lock_progress(call: Call, task: String) -> Result(Nil, Problem) {
  task_plans.lock_progress(call.tx, call.board, task)
  |> task_answer.refusable
  |> result.replace(Nil)
}

pub fn read(
  call: Call,
  owner: String,
  id: String,
) -> Result(task_answer.Answer, Problem) {
  use task <- result.try(get(call, id))
  use comments <- result.try(
    task_comments.list(call.tx, call.board, id) |> task_answer.refusable,
  )
  use attempts <- result.try(
    task_assignments.attempts(call.store, call.board, id)
    |> task_answer.refusable,
  )
  let context = context.Context(..call.context, database: call.tx)
  let board = shared.personal(context, owner, audit.Engine)
  use files <- result.map(
    attempt_history.result_files(board, id, attempts) |> task_answer.refusable,
  )
  let task = tasks.Task(..task, comment_count: list.length(comments))
  task_answer.Detail(task, comments, attempts, files)
}

fn matching(call: Call, task: tasks.Task) -> Result(Nil, Problem) {
  use model <- result.try(
    card_model.require(call.context, task.model) |> result.map_error(Turn),
  )
  use <- bool.guard(model != call.chat_model, Error(WrongChat))
  Ok(Nil)
}

pub fn worker_of(session_id: String) -> String {
  "session/" <> session_id
}

fn claim(call: Call, task: String, key: String) -> Result(tasks.Task, Problem) {
  use _ <- result.try(
    tasks.claim(
      call.store,
      board_id: call.board,
      task_id: task,
      worker_id: worker_of(call.grant.session_id),
      claim_key: key,
      ttl_seconds: call.context.turn_seconds,
      assignee: None,
    )
    |> task_answer.refusable,
  )
  // Read back the frozen choice, not a preflight snapshot of the setting.
  use held <- result.try(get(call, task))
  use _ <- result.map(matching(call, held))
  held
}

pub fn start(call: Call, task: String) -> Result(tasks.Task, Problem) {
  let claimed = claim(call, task, derived(call, "claim", ["start"]))
  use <- bool.lazy_guard(claimed == Error(Refused(tasks.NotAllowed)), fn() {
    resume(call, task, True)
  })
  use held <- result.try(claimed)
  use _ <- result.map(
    task_delivery.personal(call.tx, call.grant, call.board, held)
    |> task_answer.refusable,
  )
  held
}

/// A checkout may resume a running task, but must never claim a ready one.
pub fn checkout(call: Call, task: String) -> Result(tasks.Task, Problem) {
  resume(call, task, False)
}

fn resume(
  call: Call,
  task: String,
  starting: Bool,
) -> Result(tasks.Task, Problem) {
  use held <- result.try(get(call, task))
  use <- bool.guard(
    held.status != tasks.Running,
    Error(Refused(tasks.NotAllowed)),
  )
  use _ <- result.try(matching(call, held))
  let current = fn() {
    task_threads.current(call.tx, call.board, task) |> task_answer.refusable
  }
  use previous <- result.try(current())
  use run <- result.try(option.to_result(previous, Refused(tasks.StaleClaim)))
  use <- bool.guard(
    run.session_id != call.grant.session_id,
    Error(Refused(tasks.NotAllowed)),
  )
  use <- bool.guard(
    run.claim_no != held.claim_no,
    Error(Refused(tasks.StaleClaim)),
  )
  use <- bool.guard(
    starting && run.turn_id == call.grant.turn_id,
    Error(AlreadyRunning),
  )
  // Binding takes the card lock. The attempt could have ended while we
  // waited; only a live binding to this turn authorizes further work.
  use _ <- result.try(
    task_delivery.personal(call.tx, call.grant, call.board, held)
    |> task_answer.refusable,
  )
  use bound <- result.try(current())
  use <- bool.guard(
    bound != Some(task_threads.Run(..run, turn_id: call.grant.turn_id)),
    Error(Refused(tasks.StaleClaim)),
  )
  Ok(held)
}

/// An expired lease must be reclaimed even to release or finish it. A live
/// lease can only be ended by its exact claim number, checked against its model.
fn end_attempt(
  call: Call,
  task: tasks.Task,
  end: fn(Int) -> Result(tasks.Outcome, tasks.Refusal),
) -> Result(Nil, Problem) {
  let reclaim = fn() {
    let key = derived(call, "claim", [int.to_string(task.claim_no)])
    use held <- result.try(claim(call, task.task_id, key))
    end(held.claim_no) |> task_answer.refusable |> result.replace(Nil)
  }
  use <- bool.lazy_guard(task.status == tasks.Ready, reclaim)
  use _ <- result.try(matching(call, task))
  let ended = end(task.claim_no)
  use <- bool.lazy_guard(ended == Error(tasks.StaleClaim), reclaim)
  ended |> task_answer.refusable |> result.replace(Nil)
}

pub fn release(call: Call, task: tasks.Task) -> Result(Nil, Problem) {
  use claim_no <- end_attempt(call, task)
  tasks.release(call.store, call.board, task.task_id, claim_no)
}

/// A cancelled part is never done. Unlink it first, but only if every
/// dependent is itself an unassigned plan task.
pub fn drop(call: Call, task_id: String) -> Result(tasks.Task, Problem) {
  use task <- result.try(get(call, task_id))
  use <- bool.guard(task.status == tasks.Done, Error(Refused(tasks.NotAllowed)))
  use waiting <- result.try(
    tasks.waiting_for(call.store, call.board, task_id) |> task_answer.refusable,
  )
  use _ <- result.try(
    list.try_each(waiting, fn(child_id) {
      use _ <- result.try(lock_plan(call, child_id))
      tasks.unlink(call.store, call.board, task_id, child_id)
      |> task_answer.refusable
    }),
  )
  use _ <- result.try(
    tasks.cancel(call.store, call.board, task_id) |> task_answer.refusable,
  )
  get(call, task_id)
}

pub fn done(call: Call, task_id: String) -> Result(tasks.Task, Problem) {
  use task <- result.try(get(call, task_id))
  case task.status {
    tasks.Done -> Ok(task)
    tasks.Todo -> Error(UnfinishedParts)
    tasks.Ready | tasks.Running -> {
      use _ <- result.try(
        end_attempt(call, task, fn(claim_no) {
          tasks.finish(call.store, call.board, task_id, claim_no, result: None)
        }),
      )
      get(call, task_id)
    }
    tasks.Blocked | tasks.Review | tasks.Cancelled ->
      Error(Refused(tasks.NotAllowed))
  }
}
