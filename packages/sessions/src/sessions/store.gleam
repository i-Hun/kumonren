//// PostgreSQL helpers shared by the slices: driver errors become one typed
//// failure; a turn is locked and read, and audit events and digests are built,
//// in one place.

import audit
import gleam/bit_array
import gleam/bool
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
import sessions/stored_state
import storage

/// The error of the driver as one of this module.
pub fn query(
  result: Result(value, pog.QueryError),
) -> Result(value, StoreError) {
  result.map_error(result, fn(error) { store_error(storage.failure(error)) })
}

/// For a query that always gives one row. Any other number is a defect.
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

/// For a state of the database that should not exist.
pub fn defect(detail: String) -> StoreError {
  ports.StoreDefect(detail)
}

/// A constraint is a defect here. Where it means a refusal, use `query_or`.
pub fn store_error(failure: storage.Failure) -> StoreError {
  case failure {
    storage.Unavailable -> ports.StoreUnavailable
    storage.Constraint(name:) -> ports.StoreDefect("constraint " <> name)
    storage.Defect(detail:) -> ports.StoreDefect(detail)
  }
}

/// Lock the parent before any turn mutation, then read from a fresh snapshot.
pub fn locked_turn(
  transaction: pog.Connection,
  turn_id: String,
) -> Result(Option(decisions.TurnContent), StoreError) {
  use locked <- result.try(lock_turn(transaction, turn_id))
  use <- bool.guard(!locked, Ok(None))
  read_turn(transaction, turn_id) |> result.map(Some)
}

/// A caller that also waits for other locks must read the lease afterwards.
pub fn lock_turn(
  transaction: pog.Connection,
  turn_id: String,
) -> Result(Bool, StoreError) {
  use parent <- result.try(query(sql.lock_parent(transaction, turn_id)))
  // A fresh snapshot could see a newly opened turn whose parent we never locked.
  use <- bool.guard(parent.rows == [], Ok(False))
  use locked <- result.map(query(sql.lock_turn(transaction, turn_id)))
  locked.rows != []
}

/// Keep a personal sandbox reserved while the engine silences its commands.
pub const silence_seconds = 30

/// The turn row must be locked before this call.
pub fn read_turn(
  transaction: pog.Connection,
  turn_id: String,
) -> Result(decisions.TurnContent, StoreError) {
  use row <- result.try(
    one(sql.read_turn(transaction, turn_id, silence_seconds), fn(row) { row }),
  )
  decisions.content(
    turn_id: row.turn_id,
    session_id: row.session_id,
    question: row.question,
    state_text: row.state,
    claim_key: row.claim_key,
    claim_number: row.claim_number,
    lease: case row.lease_live {
      True -> decisions.Live
      False -> decisions.Expired
    },
    interruption: case row.may_interrupt {
      True -> decisions.InTime
      False -> decisions.TooLate
    },
    stop: stop(row.stop_requested),
    failure_code: row.failure_code,
    answer: row.answer,
    private_draft: row.private_draft,
  )
  |> result.map_error(fn(error) {
    defect(decisions.content_defect_to_string(error))
  })
}

/// The column `stop_requested` as our type.
pub fn stop(requested: Bool) -> stored_state.Stop {
  case requested {
    True -> stored_state.Requested
    False -> stored_state.NotRequested
  }
}

/// Records one audit event in the caller's transaction. The turn row must be
/// locked before this call.
pub fn record(
  transaction: pog.Connection,
  turn_id: String,
  kind: String,
  facts: List(#(String, audit.Fact)),
) -> Result(Nil, StoreError) {
  audit.record(
    transaction,
    audit.Event(turn_id:, kind:, facts: dict.from_list(facts)),
  )
  |> result.map_error(store_error)
}

/// With the session locked, only the oldest unserved message can start. An
/// explicit open supplies an id for its own message, never for an older one.
pub fn start_next(
  transaction: pog.Connection,
  session_id: String,
  requested: Option(#(Int, String)),
) -> Result(Option(String), StoreError) {
  use waiting <- result.try(query(sql.next_message(transaction, session_id)))
  case waiting.rows {
    [] -> Ok(None)
    [row, ..] -> {
      let sequence = row.sequence
      let turn_id = case requested {
        Some(#(number, id)) if number == sequence -> id
        _ ->
          crypto.strong_random_bytes(16)
          |> bit_array.base16_encode
          |> string.lowercase
      }
      use _ <- result.try(query_or(
        sql.insert_turn(transaction, turn_id, session_id, sequence),
        "turn_pkey",
        domain.TurnIdReused,
      ))
      use _ <- result.map(
        record(transaction, turn_id, "turn.opened", [
          #("session_id", audit.Code(session_id)),
          #("message_sequence", audit.Number(sequence)),
        ]),
      )
      Some(turn_id)
    }
  }
}

/// How a turn has ended.
pub type Ending {
  EndedDone
  EndedFailed
  EndedStopped
}

/// Whether an update is already due but has not reached the inbox yet.
pub type Pending =
  fn(pog.Connection, String) -> Result(Bool, storage.Failure)

/// Hears that a turn has ended, in the transaction that ends it: its writes and
/// the end are stored together or not at all. It gets the session and the turn.
pub type Tell =
  fn(pog.Connection, String, String, Ending) -> Result(Nil, storage.Failure)

/// For whoever wants to hear nothing.
pub fn tell_nobody(
  _tx: pog.Connection,
  _session_id: String,
  _turn_id: String,
  _ending: Ending,
) -> Result(Nil, storage.Failure) {
  Ok(Nil)
}

/// A terminal event and the next opening commit or roll back together.
pub fn record_final(
  transaction: pog.Connection,
  tell: Tell,
  session_id: String,
  turn_id: String,
  ending: Ending,
  facts: List(#(String, audit.Fact)),
) -> Result(Nil, StoreError) {
  let kind = case ending {
    EndedDone -> "turn.done"
    EndedFailed -> "turn.failed"
    EndedStopped -> "turn.stopped"
  }
  use _ <- result.try(
    audit.record_final(
      transaction,
      audit.Event(turn_id:, kind:, facts: dict.from_list(facts)),
    )
    |> result.map_error(store_error),
  )
  use _ <- result.try(
    tell(transaction, session_id, turn_id, ending)
    |> result.map_error(store_error),
  )
  start_next(transaction, session_id, None) |> result.replace(Nil)
}

/// A stop request closes delivery immediately, before engine confirmation.
pub fn reroute(
  transaction: pog.Connection,
  turn_id: String,
) -> Result(Nil, StoreError) {
  query(sql.reroute_corrections(transaction, turn_id)) |> result.replace(Nil)
}

/// Who ended a stopped turn.
pub type StoppedBy {
  /// Nobody held the turn when the person asked.
  User
  /// The engine confirmed that it stopped.
  Engine
  /// The engine was silent until its lease ran out.
  Lease
  /// The database was restored, and no engine of that time is left.
  Installation
}

/// Ends the turn as stopped. The turn row must be locked before this call.
pub fn end_stopped(
  transaction: pog.Connection,
  tell: Tell,
  turn_id: String,
  by: StoppedBy,
) -> Result(Nil, StoreError) {
  use _ <- result.try(reroute(transaction, turn_id))
  use session_id <- result.try(
    one(sql.mark_stopped(transaction, turn_id), fn(row) { row.session_id }),
  )
  let by = case by {
    User -> "user"
    Engine -> "engine"
    Lease -> "lease"
    Installation -> "installation"
  }
  record_final(transaction, tell, session_id, turn_id, EndedStopped, [
    #("by", audit.Code(by)),
  ])
}

/// The lower-case hex of the SHA-256 digest of the text.
pub fn digest(text: String) -> String {
  crypto.hash(crypto.Sha256, <<text:utf8>>)
  |> bit_array.base16_encode
  |> string.lowercase
}

/// The size of the text as the audit events tell it.
pub fn bytes(text: String) -> Int {
  bit_array.byte_size(bit_array.from_string(text))
}
