//// Slice: make a task wait for another one, or stop waiting.

import gleam/result
import pog.{type Connection} as _
import tasks/change_link/postgres
import tasks/checks
import tasks/domain
import tasks/failure
import tasks/persistence

/// A link that is there already, or is absent already, is no error.
pub fn handle(
  database: Connection,
  journal: persistence.Journal,
  link: domain.Link,
  change: domain.LinkChange,
) -> Result(domain.Step, failure.Error) {
  use _ <- result.try(
    checks.check_link(link) |> result.map_error(failure.Refused),
  )
  postgres.change_link(database, journal, link, change)
}
