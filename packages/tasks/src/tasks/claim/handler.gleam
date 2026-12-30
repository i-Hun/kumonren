//// Slice: a worker takes a ready task for a limited time.

import gleam/result
import pog.{type Connection} as _
import tasks/checks
import tasks/claim/postgres
import tasks/domain
import tasks/failure
import tasks/persistence

/// The caller has checked who the worker is.
pub fn handle(
  database: Connection,
  journal: persistence.Journal,
  request: domain.ClaimRequest,
) -> Result(domain.Lease, failure.Error) {
  use _ <- result.try(
    checks.check_claim(request) |> result.map_error(failure.Refused),
  )
  postgres.claim(database, journal, request)
}
