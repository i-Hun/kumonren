//// PostgreSQL helpers shared by the slices: driver errors become one typed
//// failure; a turn is locked and read, and audit events and digests are built,
//// in one place.

import audit
import gleam/bit_array
import gleam/crypto
import gleam/dict
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import pog
import sessions/decisions
import sessions/domain
import sessions/ports.{type StoreError}
import sessions/sql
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

/// Locks the turn until the end of the caller's transaction, then reads it.
pub fn locked_turn(
  tx: pog.Connection,
  turn_id: String,
) -> Result(Option(decisions.TurnContent), StoreError) {
  use locked <- result.try(query(sql.lock_turn(tx, turn_id)))
  case locked.rows {
    [row] -> read_turn(tx, row.turn_id) |> result.map(Some)
    _ -> Ok(None)
  }
}

/// The turn row must be locked before this call.
pub fn read_turn(
  tx: pog.Connection,
  turn_id: String,
) -> Result(decisions.TurnContent, StoreError) {
  use row <- result.try(one(sql.read_turn(tx, turn_id), fn(row) { row }))
  decisions.content(
    turn_id: row.turn_id,
    session_id: row.session_id,
    question: row.question,
    state_text: row.state,
    claim_key: row.claim_key,
    claim_number: row.claim_number,
    lease_live: row.lease_live,
    stop_requested: row.stop_requested,
    failure_code: row.failure_code,
    answer: row.answer,
    private_draft: row.private_draft,
  )
  |> result.map_error(defect)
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

/// The same for the event that ends the turn.
pub fn record_final(
  tx: pog.Connection,
  turn_id: String,
  kind: String,
  facts: List(#(String, audit.Fact)),
) -> Result(Nil, StoreError) {
  audit.record_final(
    tx,
    audit.Event(turn_id:, kind:, facts: dict.from_list(facts)),
  )
  |> result.map_error(store_error)
}

/// Who ended a stopped turn.
pub type StoppedBy {
  /// Nobody held the turn when the person asked.
  User
  /// The engine confirmed that it stopped.
  Engine
  /// The engine was silent until its lease ran out.
  Lease
}

/// Ends the turn as stopped. The turn row must be locked before this call.
pub fn end_stopped(
  tx: pog.Connection,
  turn_id: String,
  by: StoppedBy,
) -> Result(Nil, StoreError) {
  use _ <- result.try(query(sql.mark_stopped(tx, turn_id)))
  let by = case by {
    User -> "user"
    Engine -> "engine"
    Lease -> "lease"
  }
  record_final(tx, turn_id, "turn.stopped", [#("by", audit.Code(by))])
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
