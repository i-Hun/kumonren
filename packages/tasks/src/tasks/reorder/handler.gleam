//// Slice: place one card next to another without changing either status.

import gleam/result
import pog.{type Connection} as _
import tasks/domain
import tasks/failure
import tasks/persistence
import tasks/reorder/postgres
import tasks/reorder/request

pub fn handle(
  database: Connection,
  journal: persistence.Journal,
  request: request.Reorder,
) -> Result(domain.Step, failure.Error) {
  use _ <- result.try(
    request.validate(request) |> result.map_error(failure.Refused),
  )
  postgres.reorder(database, journal, request)
}
