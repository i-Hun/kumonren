//// Slice: read one task of a board.

import gleam/result
import pog.{type Connection} as _
import tasks/checks
import tasks/domain
import tasks/failure
import tasks/get/postgres

/// A task of another board is `UnknownTask`.
pub fn handle(
  database: Connection,
  board_id: String,
  task_id: String,
) -> Result(domain.Task, failure.Error) {
  use _ <- result.try(
    checks.check_task(board_id, task_id) |> result.map_error(failure.Refused),
  )
  postgres.get(database, board_id, task_id)
}
