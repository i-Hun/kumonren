//// Slice: read the attempts of one task.

import gleam/result
import pog.{type Connection} as _
import tasks/attempted
import tasks/attempts/postgres
import tasks/checks
import tasks/failure

/// A task that nobody has claimed has no attempts; one that does not exist is
/// `UnknownTask`.
pub fn handle(
  database: Connection,
  board_id: String,
  task_id: String,
) -> Result(List(attempted.Attempted), failure.Error) {
  use _ <- result.try(
    checks.check_task(board_id, task_id) |> result.map_error(failure.Refused),
  )
  postgres.attempts(database, board_id, task_id)
}
