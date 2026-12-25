//// PostgreSQL helper shared by the slices.

import gleam/result
import objects/ports.{type Failure}
import pog
import storage

pub fn query(result: Result(value, pog.QueryError)) -> Result(value, Failure) {
  use error <- result.map_error(result)
  case storage.failure(error) {
    storage.Unavailable -> ports.Unavailable
    storage.Constraint(name:) -> ports.Defect("constraint " <> name)
    storage.Defect(detail:) -> ports.Defect(detail)
  }
}
