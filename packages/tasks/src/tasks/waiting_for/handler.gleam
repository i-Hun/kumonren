//// Slice: find the tasks that wait for one task.

import gleam/result
import pog.{type Connection} as _
import tasks/checks
import tasks/failure
import tasks/waiting_for/postgres

/// Only tasks that have not started, because later a parent holds nobody up.
pub fn handle(
  database: Connection,
  board_id: String,
  task_id: String,
) -> Result(List(String), failure.Error) {
  use _ <- result.try(
    checks.check_task(board_id, task_id) |> result.map_error(failure.Refused),
  )
  postgres.waiting_for(database, board_id, task_id)
}
