//// Slice: a living worker moves the end of its lease.

import gleam/result
import tasks/checks
import tasks/domain
import tasks/ports

/// The new lease counts from now. A lost attempt is refused, and its worker has
/// to stop.
pub fn handle(
  store: ports.Store,
  attempt: domain.Attempt,
  ttl_seconds: Int,
) -> Result(domain.Lease, ports.StoreError) {
  let checked = {
    use _ <- result.try(checks.check_attempt(attempt))
    checks.check_ttl(ttl_seconds)
  }
  use _ <- result.try(result.map_error(checked, ports.Refused))
  store.heartbeat(attempt, ttl_seconds)
}
