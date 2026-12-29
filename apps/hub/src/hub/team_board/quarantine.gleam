import gleam/bool
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import hub/team_board/attempt_end
import hub/team_board/shared.{type Board, type Problem}
import sessions
import task_goals
import tasks

/// A refused opening has no turn for the settler to follow. Close the claim
/// here, including an expired claim recovered after a hub restart.
pub fn quarantine(
  board: Board,
  task: tasks.Task,
  revision: Int,
  plan: task_goals.Plan,
) -> Result(Nil, Problem) {
  use _ <- result.try(blocked(
    board,
    task,
    revision,
    plan,
    tasks.NoAccess,
    "the agent is quarantined",
    tasks.AgentQuarantined,
  ))
  Error(shared.Turn(sessions.AgentQuarantined))
}

/// A run that cannot take the files of its card would be tried again without
/// end, so the card says why it stopped. `TryAgain` is worth another try.
pub fn without_files(
  board: Board,
  task: tasks.Task,
  revision: Int,
  plan: task_goals.Plan,
  problem: Problem,
) -> Result(String, Problem) {
  use <- bool.guard(problem == shared.Refused(tasks.TryAgain), Error(problem))
  use _ <- result.try(blocked(
    board,
    task,
    revision,
    plan,
    tasks.NeedsInput,
    "the files of the card could not be copied into the run",
    tasks.CardFilesNotCopied,
  ))
  Error(problem)
}

fn blocked(
  board: Board,
  task: tasks.Task,
  revision: Int,
  plan: task_goals.Plan,
  reason: tasks.BlockReason,
  note: String,
  notice: tasks.SystemNotice,
) -> Result(Nil, Problem) {
  use attempts <- result.try(shared.attempts(board, task.task_id))
  use attempt <- result.try(
    list.find(attempts, fn(attempt) { attempt.claim_no == revision })
    |> result.replace_error(shared.Refused(tasks.StaleClaim)),
  )
  use _ <- result.try(
    attempt_end.end_attempt(board, task, attempt, fn(claim_no) {
      tasks.block_noticed(
        board.store,
        shared.id(board),
        task.task_id,
        claim_no,
        reason,
        note,
        Some(notice),
      )
    }),
  )
  case plan.start {
    None -> Ok(Nil)
    Some(_) ->
      task_goals.unschedule(shared.goals(board.context), task.task_id, note:)
      |> shared.refusable
  }
}
