//// The actions of a member on one task. Every one is safe to send again: it
//// names the attempt or the assignment that the member saw.

import audit
import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/record
import hub/task_evidence as evidence
import hub/team_board/attempt_end
import hub/team_board/personal
import hub/team_board/planning
import hub/team_board/result_check
import hub/team_board/review
import hub/team_board/runs
import hub/team_board/settle
import hub/team_board/shared.{type Board, type Problem}
import hub/team_board/start
import rights
import sessions
import task_assignments
import task_goals
import tasks

const denied = shared.Refused(tasks.NotAllowed)

pub type Wanted {
  Wanted(
    action: String,
    revision: Option(Int),
    assignee: Option(String),
    assignment: Option(Int),
    result: Option(String),
    note: Option(String),
    waits_for: List(String),
    /// `Some(None)` asks for a classic card.
    plan: Option(Option(task_goals.Goal)),
    start_at: Option(Int),
    model: Option(String),
  )
}

pub fn run(
  board: Board,
  person_id: String,
  task: tasks.Task,
  wanted: Wanted,
) -> Result(tasks.Outcome, Problem) {
  let task_id = task.task_id
  let board_id = shared.id(board)
  let seen = fn(next: fn(Int) -> Result(tasks.Outcome, Problem)) {
    case wanted.revision {
      Some(revision) -> next(revision)
      None -> Error(shared.Refused(tasks.Invalid("revision")))
    }
  }
  case wanted.action {
    "assign" -> {
      use repeat <- result.try(assign(board, task, wanted))
      planning.reassigned(board, task, wanted.assignee, repeat)
    }
    "start" ->
      seen(fn(revision) {
        use repeat <- result.try(start.run(board, person_id, task, revision))
        planning.unschedule(board, task_id) |> result.replace(repeat)
      })
    "plan" -> seen(planning.plan(board, task, _, wanted.plan))
    "schedule" ->
      seen(planning.schedule(board, person_id, task, _, wanted.start_at))
    "finish" -> seen(finish(board, person_id, task, _, wanted.result))
    "release" -> seen(release(board, task, _, tasks.release))
    "accept" -> {
      use claim_no <- seen
      use <- bool.guard(task.agent_review, Error(denied))
      tasks.accept(board.store, board_id:, task_id:, claim_no:)
      |> shared.refusable
    }
    "send_back" -> seen(review.returned(board, task, _, wanted.note))
    "unblock" -> {
      use claim_no <- seen
      tasks.unblock(board.store, board_id:, task_id:, claim_no:)
      |> shared.refusable
    }
    "stop" ->
      seen(fn(revision) {
        use repeat <- result.try(stop(board, person_id, task, revision))
        planning.stopped(board, task, repeat)
      })
    "cancel" -> {
      use repeat <- result.try(cancel(board, task))
      planning.unschedule(board, task_id) |> result.replace(repeat)
    }
    "link" -> {
      use _ <- result.try(list.try_each(wanted.waits_for, exists(board, _)))
      links(board, task_id, wanted.waits_for, tasks.link)
    }
    "unlink" -> links(board, task_id, wanted.waits_for, tasks.unlink)
    _ -> Error(shared.Refused(tasks.Invalid("action")))
  }
}

/// Only personal boards have a draft column. A named person must own that board.
pub fn check_assignee(
  board: Board,
  assignee: Option(String),
) -> Result(Nil, Problem) {
  case assignee {
    None -> Ok(Nil)
    Some(name) if name == shared.agent -> Ok(Nil)
    Some("draft") if board.owner != None -> Ok(Nil)
    Some(_) if assignee == board.owner -> Ok(Nil)
    Some(_) if board.owner != None ->
      Error(shared.Refused(tasks.Invalid("assignee")))
    Some(person) ->
      case board.context.conversations.may_use(person, shared.id(board)) {
        Ok(Nil) -> Ok(Nil)
        Error(refusal) -> Error(shared.Members(refusal))
      }
      |> result.map_error(not_a_member)
  }
}

fn not_a_member(problem: Problem) -> Problem {
  case problem {
    shared.Members(refusal) ->
      case refusal {
        rights.NotFound | rights.Denied | rights.Invalid(..) ->
          shared.Refused(tasks.Invalid("assignee"))
        rights.TryAgain
        | rights.TeamExists
        | rights.RoleChanged
        | rights.LastAdministrator
        | rights.AdministratorExists
        | rights.Failed(..) -> problem
      }
    shared.Refused(..)
    | shared.Turn(..)
    | shared.NotAssignee
    | shared.NoSandbox
    | shared.ModelChanged
    | shared.ConversationUsed -> problem
  }
}

fn assign(
  board: Board,
  task: tasks.Task,
  wanted: Wanted,
) -> Result(tasks.Outcome, Problem) {
  let assignee = wanted.assignee
  use seen <- result.try(option.to_result(
    wanted.assignment,
    shared.Refused(tasks.Invalid("assignment")),
  ))
  use <- bool.guard(task.agent_review, Error(denied))
  use acceptance <- result.try(result_check.reassigned(
    board,
    task.task_id,
    assignee,
  ))
  use _ <- result.try(case board.owner {
    None ->
      evidence.check_review_for(task.body, acceptance, task.agent_review)
      |> shared.refusable
    Some(_) -> Ok(Nil)
  })
  use _ <- result.try(check_assignee(board, assignee))
  let apply = fn(store) {
    task_assignments.assign_if_current(
      store,
      shared.id(board),
      task,
      seen,
      assignee,
      acceptance,
    )
    |> shared.refusable
  }
  case board.owner, wanted.model {
    Some(owner), Some(model) if assignee == Some(shared.agent) ->
      personal.assign_confirmed(board, owner, task.task_id, model, apply)
    _, _ -> apply(board.store)
  }
}

/// Looked at before the first link, so that an unknown task leaves none.
fn exists(board: Board, parent_id: String) -> Result(Nil, Problem) {
  case shared.get(board, parent_id) {
    Ok(_) -> Ok(Nil)
    Error(problem) ->
      case problem == shared.Refused(tasks.Invalid("task_id")) {
        True -> Error(shared.Refused(tasks.Invalid("parent_id")))
        False -> Error(problem)
      }
  }
}

fn links(
  board: Board,
  task_id: String,
  parents: List(String),
  change: fn(tasks.Store, String, String, String) ->
    Result(tasks.Outcome, tasks.Refusal),
) -> Result(tasks.Outcome, Problem) {
  use <- bool.guard(
    parents == [],
    Error(shared.Refused(tasks.Invalid("waits_for"))),
  )
  list.try_fold(parents, tasks.Repeated, fn(previous, parent_id) {
    use outcome <- result.map(
      change(board.store, shared.id(board), parent_id, task_id)
      |> shared.refusable,
    )
    case outcome {
      tasks.Applied -> tasks.Applied
      tasks.Repeated -> previous
    }
  })
}

fn attempt_of(
  board: Board,
  task_id: String,
  claim_no: Int,
) -> Result(Option(task_assignments.Attempted), Problem) {
  use attempts <- result.map(shared.attempts(board, task_id))
  list.find(attempts, fn(attempt) { attempt.claim_no == claim_no })
  |> option.from_result
}

/// Only for a task of a person: the agent closes nothing, its turn does.
fn finish(
  board: Board,
  person_id: String,
  task: tasks.Task,
  revision: Int,
  text: Option(String),
) -> Result(tasks.Outcome, Problem) {
  use <- bool.guard(
    task.assignee != Some(person_id) || shared.requires_evidence(board, task),
    Error(shared.NotAssignee),
  )
  let end = fn(claim_no) {
    tasks.finish(
      board.store,
      board_id: shared.id(board),
      task_id: task.task_id,
      claim_no:,
      result: text,
    )
  }
  use found <- result.try(attempt_of(board, task.task_id, revision))
  use later <- result.try(attempt_of(board, task.task_id, revision + 1))
  case found, later {
    // The lease had expired and the first call claimed the task again.
    _, Some(later)
      if task.status == tasks.Done
      && later.result == text
      && task.claim_no == revision + 1
    -> Ok(tasks.Repeated)
    Some(attempt), _ -> attempt_end.end_attempt(board, task, attempt, end)
    None, _ -> Error(shared.Refused(tasks.StaleClaim))
  }
}

/// A racing start checks the release and stops its turn too.
fn release(
  board: Board,
  task: tasks.Task,
  revision: Int,
  end: fn(tasks.Store, String, String, Int) ->
    Result(tasks.Outcome, tasks.Refusal),
) -> Result(tasks.Outcome, Problem) {
  use attempts <- result.try(shared.attempts(board, task.task_id))
  use active <- result.try(runs.has_active_turn(board, task.task_id, attempts))
  use <- bool.guard(active && task.claim_no == revision, Error(denied))
  let end = end(board.store, shared.id(board), task.task_id, _)
  case list.find(attempts, fn(attempt) { attempt.claim_no == revision }) {
    Ok(attempt) -> {
      use outcome <- result.try(attempt_end.end_attempt(
        board,
        task,
        attempt,
        end,
      ))
      use _ <- result.map(case shared.worker(attempt) {
        shared.Agent(person:, origin:) ->
          runs.stop_revision(board, person, origin, task.task_id, revision)
        shared.Person(..) -> Ok(Nil)
      })
      outcome
    }
    Error(Nil) -> Error(shared.Refused(tasks.StaleClaim))
  }
}

/// Stop a running turn, or end an attempt without one: nothing works before a
/// result is checked and between two cycles of a goal.
fn stop(
  board: Board,
  person_id: String,
  task: tasks.Task,
  revision: Int,
) -> Result(tasks.Outcome, Problem) {
  let stale = shared.Refused(tasks.StaleClaim)
  use <- bool.guard(task.claim_no != revision, Error(stale))
  let task_id = task.task_id
  let idle = fn() {
    // A ready card of a personal agent would start again by itself.
    let end = case board.owner {
      Some(_) -> personal.stop
      None -> tasks.release
    }
    release(board, task, revision, end)
  }
  case task.status {
    tasks.Todo | tasks.Ready -> Ok(tasks.Repeated)
    tasks.Running if task.assignee == Some(shared.agent) -> {
      use attempts <- result.try(shared.attempts(board, task_id))
      case shared.latest_run(attempts) {
        Some(#(person, origin)) -> {
          use found <- result.try(runs.turn(board, person, origin, task_id))
          use goal <- result.try(shared.is_goal(board, task_id))
          let works = case found {
            Some(#(_, turn)) -> !goal || shared.is_active(turn.state)
            None -> False
          }
          use <- bool.lazy_guard(!works, idle)
          let ask = runs.stop_revision(board, person, origin, task_id, revision)
          use _ <- result.try(ask)
          let turn = settle.on_board(board, task)
          use now <- result.try(shared.get(board, task_id))
          // The next cycle can start on the same claim before settlement.
          let stopped = case goal && now.status == tasks.Running {
            False -> Ok(tasks.Applied)
            True if now.claim_no != revision -> Error(stale)
            True ->
              case turn {
                None -> Error(denied)
                Some(turn) if turn.state == sessions.Stopping ->
                  Ok(tasks.Applied)
                Some(turn) -> {
                  use <- bool.guard(shared.is_active(turn.state), Error(denied))
                  idle()
                }
              }
          }
          use outcome <- result.map(stopped)
          // The hub may release the task, but the member asked for the stop.
          record.keep(
            board.context,
            record.action(
              audit.Person(person_id),
              None,
              "task.stop",
              "task/" <> task_id,
              audit.Done,
            ),
          )
          outcome
        }
        None -> Error(denied)
      }
    }
    tasks.Running
    | tasks.Blocked
    | tasks.Review
    | tasks.Done
    | tasks.Cancelled -> Error(denied)
  }
}

/// Cancel before stopping turns: a racing start sees the cancellation.
fn cancel(board: Board, task: tasks.Task) -> Result(tasks.Outcome, Problem) {
  let task_id = task.task_id
  let board_id = shared.id(board)
  use <- bool.guard(task.status == tasks.Done, Error(denied))
  use waiting <- result.try(personal.released_by_cancel(board, task_id))
  use _ <- result.try(
    list.try_each(waiting, fn(child_id) {
      tasks.unlink(board.store, board_id:, parent_id: task_id, child_id:)
      |> shared.refusable
    }),
  )
  use repeat <- result.try(
    tasks.cancel(board.store, board_id:, task_id:) |> shared.refusable,
  )
  let review_result = review.cancel(board, task)
  use attempts <- result.try(shared.attempts(board, task_id))
  let stopped = case shared.latest_run(attempts) {
    Some(#(person, origin)) -> runs.stop(board, person, origin, task_id)
    None -> Ok(Nil)
  }
  case review_result {
    Error(problem) -> Error(problem)
    Ok(Nil) -> stopped |> result.replace(repeat)
  }
}
