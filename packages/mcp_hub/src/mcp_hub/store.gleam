//// Helpers that the adapters of this module share.

import gleam/result
import mcp_hub/ports
import pog
import storage

/// The one place where driver failures become port failures.
pub fn failure(failure: storage.Failure) -> ports.StoreError {
  case failure {
    storage.Unavailable -> ports.StoreUnavailable
    storage.Constraint(name:) -> ports.StoreDefect("constraint " <> name)
    storage.Defect(detail:) -> ports.StoreDefect(detail)
  }
}

pub fn query(
  result: Result(value, pog.QueryError),
) -> Result(value, ports.StoreError) {
  result.map_error(result, fn(error) { failure(storage.failure(error)) })
}

/// For a state of the database that should not exist.
pub fn defect(detail: String) -> ports.StoreError {
  ports.StoreDefect(detail)
}
