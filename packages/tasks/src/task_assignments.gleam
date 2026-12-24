//// The second public file of the tasks module, because `tasks` is full: who a
//// task is for, what its attempts gave and what an assignee runs. The store,
//// the refusals and the rules of `tasks` hold here too.

import gleam/list
import gleam/option.{type Option}
import tasks
import tasks/assign/handler as assign_handler
import tasks/attempts/handler as attempts_handler
import tasks/domain
import tasks/running/handler as running_handler

/// Whether a person accepts the result of a task.
/// Whether the owner of a task reviews a finished attempt before it counts.
pub type Acceptance =
  domain.Acceptance

pub const needs_review = domain.NeedsReview

pub const no_review = domain.NoReview

/// What the owner did with an attempt.
pub type Answer {
  Accepted
  SentBack
  Unblocked
}

/// One claim of a task.
pub type Attempted {
  Attempted(
    claim_no: Int,
    worker_id: String,
    /// What a finished attempt produced.
    result: Option(String),
    /// What the owner wrote when sending it back.
    note: Option(String),
    answer: Option(Answer),
  )
}

/// Changes who a `todo` or `ready` task is for and whether its result is
/// accepted by a person. `seen` is the `assignment_no` that the caller saw.
/// Values that the task already has are `Repeated`; else another number than
/// `seen` is `NotAllowed`, so that a late retry never undoes a newer assignment.
pub fn assign(
  store: tasks.Store,
  board_id board_id: String,
  task_id task_id: String,
  seen seen: Int,
  assignee assignee: Option(String),
  acceptance acceptance: Acceptance,
) -> Result(tasks.Outcome, tasks.Refusal) {
  assign_handler.handle(
    store,
    domain.Assignment(board_id:, task_id:, seen:, assignee:, acceptance:),
  )
  |> tasks.answered(tasks.outcome)
}

/// The claims of a task, oldest first.
pub fn attempts(
  store: tasks.Store,
  board_id board_id: String,
  task_id task_id: String,
) -> Result(List(Attempted), tasks.Refusal) {
  attempts_handler.handle(store, board_id, task_id)
  |> tasks.answered(list.map(_, attempted))
}

/// Board and task ids of the `running` tasks of an assignee on every board,
/// oldest first; at most 100.
pub fn running(
  store: tasks.Store,
  assignee assignee: String,
) -> Result(List(#(String, String)), tasks.Refusal) {
  running_handler.handle(store, assignee)
  |> tasks.answered(fn(found) { found })
}

fn attempted(attempted: domain.Attempted) -> Attempted {
  Attempted(
    claim_no: attempted.claim_no,
    worker_id: attempted.worker_id,
    result: attempted.result,
    note: attempted.note,
    answer: option.map(attempted.answer, fn(answer) {
      case answer {
        domain.Accepted -> Accepted
        domain.SentBack -> SentBack
        domain.Unblocked -> Unblocked
      }
    }),
  )
}
