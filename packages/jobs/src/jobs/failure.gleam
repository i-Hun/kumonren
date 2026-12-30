//// Turns database errors into the errors of this module.

import gleam/result
import pog
import storage

/// Why a database operation failed.
pub type StoreError {
  /// Not executed, or the outcome is unknown.
  StoreUnavailable
  /// A defect. Trying again will not help.
  StoreDefect(detail: String)
}

/// A constraint is a defect here.
pub fn typed(
  result: Result(value, pog.QueryError),
) -> Result(value, StoreError) {
  use error <- result.map_error(result)
  case storage.failure(error) {
    storage.Unavailable -> StoreUnavailable
    storage.Constraint(name:) -> StoreDefect("constraint " <> name)
    storage.Defect(detail:) -> StoreDefect(detail)
  }
}
