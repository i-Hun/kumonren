//// PostgreSQL helper shared by the slices.

import api_keys/ports.{type StoreError}
import gleam/result
import pog
import storage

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
