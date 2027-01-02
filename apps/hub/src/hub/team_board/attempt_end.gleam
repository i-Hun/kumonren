//// Ends one claimed attempt of a task, recovering a stale lease first.

import gleam/int
import gleam/result
import hub/team_board/shared.{type Board, type Problem}
import task_assignments
import task_threads
import tasks

pub fn end_attempt(
  board: Board,
  task: tasks.Task,
  attempt: task_assignments.Attempted,
  change: fn(Int) -> Result(tasks.Outcome, tasks.Refusal),
) -> Result(tasks.Outcome, Problem) {
  let first = change(attempt.claim_no)
  case first == Error(tasks.StaleClaim) {
    False -> shared.refusable(first)
    True -> {
      // Recover only the exact running revision, never a new attempt after
      // a release, a change of model or an explicit continuation.
      use lease <- result.try(
        task_threads.recover(
          board.store,
          shared.id(board),
          task.task_id,
          successor(attempt),
          attempt.claim_no,
          shared.lease_seconds,
          task.assignee,
        )
        |> shared.refusable,
      )
      change(lease.claim_no) |> shared.refusable
    }
  }
}

fn successor(attempt: task_assignments.Attempted) -> String {
  case shared.worker(attempt) {
    shared.Agent(person:, origin:) ->
      "agent/" <> person <> "/" <> int.to_string(origin)
    shared.Person(..) -> attempt.worker_id
  }
}

pub fn keep_lease(
  board: Board,
  task_id: String,
  claim_no: Int,
) -> Result(Nil, Problem) {
  case
    tasks.heartbeat(
      board.store,
      board_id: shared.id(board),
      task_id:,
      claim_no:,
      ttl_seconds: shared.lease_seconds,
    )
  {
    Ok(_) -> Ok(Nil)
    // An expired lease is claimed again when the turn has ended.
    Error(refusal) ->
      case refusal == tasks.StaleClaim {
        True -> Ok(Nil)
        False -> Error(shared.Refused(refusal))
      }
  }
}

/// The result of a goal is checked first, by `team_board/goal_loop`.
pub fn unless_goal(
  board: Board,
  task: tasks.Task,
  attempt: task_assignments.Attempted,
  finish: fn() -> Result(Nil, Problem),
) -> Result(Nil, Problem) {
  use goal <- result.try(shared.is_goal(board, task.task_id))
  case goal {
    True -> keep_lease(board, task.task_id, attempt.claim_no)
    False -> finish()
  }
}
