//// PostgreSQL helper shared by the adapters: a failure of our own table in the
//// words of the registry, so that a caller has one set of refusals.

import gleam/result
import pog
import registry
import storage

pub fn query(
  result: Result(value, pog.QueryError),
) -> Result(value, registry.Refusal) {
  use error <- result.map_error(result)
  case storage.failure(error) {
    storage.Unavailable -> registry.TryAgain
    storage.Constraint(name:) -> registry.Failed(detail: "constraint " <> name)
    storage.Defect(detail:) -> registry.Failed(detail:)
  }
}
