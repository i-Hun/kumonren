//// Slice: a living worker moves the end of its lease.

import gleam/result
import pog.{type Connection} as _
import tasks/checks
import tasks/domain
import tasks/failure
import tasks/heartbeat/postgres

/// Answers what is left of the lease, a new one counts from now. A lost attempt
/// is refused, and its worker has to stop.
pub fn handle(
  database: Connection,
  attempt: domain.Attempt,
  ttl_seconds: Int,
) -> Result(domain.Lease, failure.Error) {
  let checked = {
    use _ <- result.try(checks.check_attempt(attempt))
    checks.check_ttl(ttl_seconds)
  }
  use _ <- result.try(result.map_error(checked, failure.Refused))
  postgres.heartbeat(database, attempt, ttl_seconds)
}
