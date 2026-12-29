//// Turns database errors into the errors of this module.

import gleam/result
import jobs/ports.{type StoreError, StoreDefect, StoreUnavailable}
import pog
import storage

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
