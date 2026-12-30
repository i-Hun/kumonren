//// Helpers of the adapters, shared by the slices.

import gleam/result
import objects
import pog
import storage

pub type StoreError {
  /// Not stored, or unknown. Safe to send again.
  StoreUnavailable
  /// A defect. Sending again will not help.
  StoreDefect(detail: String)
}

/// The error of the driver as one of this module.
pub fn query(
  result: Result(value, pog.QueryError),
) -> Result(value, StoreError) {
  use error <- result.map_error(result)
  case storage.failure(error) {
    storage.Unavailable -> StoreUnavailable
    storage.Constraint(name:) -> StoreDefect("constraint " <> name)
    storage.Defect(detail:) -> StoreDefect(detail)
  }
}

pub fn object(
  result: Result(value, objects.Failure),
) -> Result(value, StoreError) {
  use failure <- result.map_error(result)
  case failure {
    objects.TryAgain -> StoreUnavailable
    objects.Failed(detail:) -> StoreDefect(detail)
  }
}
