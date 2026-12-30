//// PostgreSQL helpers shared by the slices.

import gleam/int
import gleam/result
import history/codec
import history/domain.{type Recorded, Recorded}
import pog
import storage

/// Why the store did not do a step.
pub type StoreError {
  /// Not stored, or unknown. Safe to send again with the same request key.
  StoreUnavailable
  /// A defect. Sending again will not help.
  StoreDefect(detail: String)
  /// The transaction refused the event in the state of the turn it saw. A
  /// later try may pass once that state changes.
  StoreRefused(domain.Refusal)
}

/// The error of the driver as one of this module.
pub fn query(
  result: Result(value, pog.QueryError),
) -> Result(value, StoreError) {
  result.map_error(result, fn(error) { store_error(storage.failure(error)) })
}

/// A constraint is a defect here: the rules are checked under the lock before
/// the write.
pub fn store_error(failure: storage.Failure) -> StoreError {
  case failure {
    storage.Unavailable -> StoreUnavailable
    storage.Constraint(name:) -> StoreDefect("constraint " <> name)
    storage.Defect(detail:) -> StoreDefect(detail)
  }
}

/// The event of a row. A row that cannot be read is a defect.
pub fn recorded(
  sequence: Int,
  kind: String,
  body: String,
) -> Result(Recorded, StoreError) {
  codec.decode(kind, body)
  |> result.map(Recorded(sequence, _))
  |> result.replace_error(StoreDefect(
    "event " <> int.to_string(sequence) <> " cannot be read as " <> kind,
  ))
}
