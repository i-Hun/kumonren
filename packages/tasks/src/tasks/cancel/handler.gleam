//// Slice: the owner gives a task up.

import gleam/result
import pog.{type Connection} as _
import tasks/cancel/postgres
import tasks/checks
import tasks/domain
import tasks/failure
import tasks/persistence

/// A repeat is no error. A task that is done cannot be cancelled.
pub fn handle(
  database: Connection,
  journal: persistence.Journal,
  board_id: String,
  task_id: String,
) -> Result(domain.Step, failure.Error) {
  use _ <- result.try(
    checks.check_task(board_id, task_id) |> result.map_error(failure.Refused),
  )
  postgres.cancel(database, journal, board_id, task_id)
}
