//// Database failures in the call and plan records.

import gleam/result
import pog
import storage

pub type StoreError {
  /// Not stored, or unknown.
  StoreUnavailable
  StoreDefect(detail: String)
}

pub fn map_query(
  result: Result(value, pog.QueryError),
) -> Result(value, StoreError) {
  result.map_error(result, from_query)
}

fn from_query(error: pog.QueryError) -> StoreError {
  case storage.failure(error) {
    storage.Unavailable -> StoreUnavailable
    storage.Constraint(name:) -> StoreDefect("constraint " <> name)
    storage.Defect(detail:) -> StoreDefect(detail)
  }
}
