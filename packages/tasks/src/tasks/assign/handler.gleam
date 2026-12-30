//// Slice: say who a task is for, before it starts.

import gleam/result
import pog.{type Connection} as _
import tasks/assign/postgres
import tasks/checks
import tasks/domain
import tasks/failure
import tasks/persistence

/// The same values again are no error, whatever the task does now.
pub fn handle(
  database: Connection,
  journal: persistence.Journal,
  assignment: domain.Assignment,
) -> Result(domain.Step, failure.Error) {
  use _ <- result.try(
    checks.check_assignment(assignment) |> result.map_error(failure.Refused),
  )
  postgres.assign(database, journal, assignment)
}
