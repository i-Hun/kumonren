import gleam/result
import hub/message_intake
import hub/team_board/goal_verdict.{type Run}
import hub/team_board/shared.{type Problem}
import task_assignments

pub fn stopped(run: Run) -> Result(Bool, Problem) {
  task_assignments.attempt_stopped(
    run.board.context.database,
    run.task.task_id,
    run.origin,
    run.person,
  )
  |> result.map_error(fn(error) { shared.Turn(message_intake.failed(error)) })
}
