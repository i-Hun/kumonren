//// Slice: a worker takes a ready task for a limited time.

import gleam/result
import tasks/checks
import tasks/domain
import tasks/ports

pub fn handle(
  store: ports.Store,
  request: domain.ClaimRequest,
) -> Result(domain.Lease, ports.StoreError) {
  use _ <- result.try(
    checks.check_claim(request) |> result.map_error(ports.Refused),
  )
  store.claim(request)
}
