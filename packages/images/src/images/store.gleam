//// Helpers of the adapters, shared by the slices.

import gleam/result
import images/ports.{type StoreError}
import objects
import pog
import storage

/// The error of the driver as one of this module.
pub fn query(
  result: Result(value, pog.QueryError),
) -> Result(value, StoreError) {
  use error <- result.map_error(result)
  case storage.failure(error) {
    storage.Unavailable -> ports.StoreUnavailable
    storage.Constraint(name:) -> ports.StoreDefect("constraint " <> name)
    storage.Defect(detail:) -> ports.StoreDefect(detail)
  }
}

pub fn object(
  result: Result(value, objects.Failure),
) -> Result(value, StoreError) {
  use failure <- result.map_error(result)
  case failure {
    objects.TryAgain -> ports.StoreUnavailable
    objects.Failed(detail:) -> ports.StoreDefect(detail)
  }
}
