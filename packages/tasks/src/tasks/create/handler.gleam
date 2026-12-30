//// Slice: put a new task on a board.

import gleam/result
import pog.{type Connection} as _
import tasks/checks
import tasks/create/postgres
import tasks/domain
import tasks/failure
import tasks/persistence

/// The task id is the request key: the same task again is no error.
pub fn handle(
  database: Connection,
  journal: persistence.Journal,
  task: domain.NewTask,
) -> Result(domain.Step, failure.Error) {
  use task <- result.try(
    checks.check_new_task(task) |> result.map_error(failure.Refused),
  )
  postgres.create(database, journal, task)
}
