//// PostgreSQL helpers shared by the slices: driver errors become one typed
//// failure, and audit events and digests are built in one place.

import audit
import gleam/bit_array
import gleam/crypto
import gleam/dict
import gleam/result
import gleam/string
import pog
import sessions/domain
import sessions/ports.{type StoreError}
import storage

pub fn query(
  result: Result(value, pog.QueryError),
) -> Result(value, StoreError) {
  result.map_error(result, fn(error) { store_error(storage.failure(error)) })
}

pub fn one(
  result: Result(pog.Returned(row), pog.QueryError),
  read: fn(row) -> value,
) -> Result(value, StoreError) {
  use returned <- result.try(query(result))
  case returned.rows {
    [row] -> Ok(read(row))
    _ -> Error(ports.StoreDefect("expected exactly one row"))
  }
}

/// A query whose named constraint means a refusal, not a defect.
pub fn query_or(
  result: Result(value, pog.QueryError),
  constraint constraint: String,
  refusal refusal: domain.Refusal,
) -> Result(value, StoreError) {
  case result {
    Ok(value) -> Ok(value)
    Error(pog.ConstraintViolated(constraint: name, ..)) if name == constraint ->
      Error(ports.StoreRefused(refusal))
    Error(error) -> Error(store_error(storage.failure(error)))
  }
}

pub fn defect(detail: String) -> StoreError {
  ports.StoreDefect(detail)
}

pub fn store_error(failure: storage.Failure) -> StoreError {
  case failure {
    storage.Unavailable -> ports.StoreUnavailable
    storage.Constraint(name:) -> ports.StoreDefect("constraint " <> name)
    storage.Defect(detail:) -> ports.StoreDefect(detail)
  }
}

/// Records one audit event in the caller's transaction. The turn row must be
/// locked before this call.
pub fn record(
  tx: pog.Connection,
  turn_id: String,
  kind: String,
  facts: List(#(String, audit.Fact)),
) -> Result(Nil, StoreError) {
  audit.record(tx, audit.Event(turn_id:, kind:, facts: dict.from_list(facts)))
  |> result.map_error(store_error)
}

/// The lower-case hex of the SHA-256 digest of the text.
pub fn digest(text: String) -> String {
  crypto.hash(crypto.Sha256, <<text:utf8>>)
  |> bit_array.base16_encode
  |> string.lowercase
}

pub fn bytes(text: String) -> Int {
  bit_array.byte_size(bit_array.from_string(text))
}
