//// What the PostgreSQL adapters of both slices share.

import gleam/result
import mattermost/ports.{type Failure}
import pog
import storage

/// The database and one chat of it.
pub type Store =
  ports.Store(pog.Connection)

/// A constraint is a defect here.
pub fn failure(failure: storage.Failure) -> Failure {
  case failure {
    storage.Unavailable -> ports.Unavailable
    storage.Constraint(name:) -> ports.Defect(name)
    storage.Defect(detail:) -> ports.Defect(detail)
  }
}

/// The error of the driver as one of this module.
pub fn query(
  returned: Result(pog.Returned(row), pog.QueryError),
) -> Result(pog.Returned(row), Failure) {
  result.map_error(returned, fn(error) { failure(storage.failure(error)) })
}
