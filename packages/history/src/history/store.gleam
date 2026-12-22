//// PostgreSQL helpers shared by the slices.

import gleam/int
import gleam/result
import history/codec
import history/domain.{type Recorded, Recorded}
import history/ports.{type StoreError}
import pog
import storage

pub fn query(
  result: Result(value, pog.QueryError),
) -> Result(value, StoreError) {
  result.map_error(result, fn(error) { store_error(storage.failure(error)) })
}

pub fn store_error(failure: storage.Failure) -> StoreError {
  case failure {
    storage.Unavailable -> ports.StoreUnavailable
    storage.Constraint(name:) -> ports.StoreDefect("constraint " <> name)
    storage.Defect(detail:) -> ports.StoreDefect(detail)
  }
}

pub fn recorded(
  sequence: Int,
  kind: String,
  body: String,
) -> Result(Recorded, StoreError) {
  codec.decode(kind, body)
  |> result.map(Recorded(sequence, _))
  |> result.replace_error(ports.StoreDefect(
    "event " <> int.to_string(sequence) <> " cannot be read as " <> kind,
  ))
}
