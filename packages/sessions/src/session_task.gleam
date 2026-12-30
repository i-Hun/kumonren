//// Task input can only be attached to an exact live turn. These operations
//// run inside the caller's transaction and never schedule work.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import sessions
import sessions/accept_message/postgres as message_postgres
import sessions/sql as shared
import sessions/steer_task/sql
import sessions/store
import sessions/stored_state
import storage

pub fn lock(
  tx: pog.Connection,
  session_id: String,
) -> Result(Nil, storage.Failure) {
  shared.lock_session(tx, session_id)
  |> result.map_error(storage.failure)
  |> result.replace(Nil)
}

/// A message routed as a correction of some other turn is not an opening.
pub fn opening(
  tx: pog.Connection,
  session_id: String,
  sequence: Int,
) -> Result(Option(String), storage.Failure) {
  use found <- result.map(
    sql.opening(tx, session_id, sequence) |> result.map_error(storage.failure),
  )
  list.first(found.rows)
  |> result.map(fn(row) { row.turn_id })
  |> option.from_result
}

/// Prove the board opening, not a human turn in the same session.
pub fn executor_opening(
  db: pog.Connection,
  session: String,
  key: String,
) -> Result(Option(String), storage.Failure) {
  use found <- result.map(
    sql.executor_opening(db, session, key) |> result.map_error(storage.failure),
  )
  list.first(found.rows)
  |> result.map(fn(row) { row.turn_id })
  |> option.from_result
}

pub type ExecutorObservation {
  ExecutorObservation(turn: Option(sessions.Turn), claimed: Bool, late: Bool)
}

/// In the address order, the board opening or the explicit continuing turn
/// and its deadline state. An absent opening is not an unreadable continuation.
pub fn executor_observations(
  db: pog.Connection,
  addresses: List(#(String, String, String)),
  deadline: String,
) -> Result(List(ExecutorObservation), storage.Failure) {
  let #(sessions, keys, latest) =
    list.fold_right(addresses, #([], [], []), fn(acc, address) {
      #([address.0, ..acc.0], [address.1, ..acc.1], [address.2, ..acc.2])
    })
  use found <- result.try(
    sql.executor_observations(db, sessions, keys, latest, deadline)
    |> result.map_error(storage.failure),
  )
  list.try_map(found.rows, observation)
}

fn observation(
  row: sql.ExecutorObservationsRow,
) -> Result(ExecutorObservation, storage.Failure) {
  case row.turn_id, row.state {
    None, None if !row.continued -> Ok(ExecutorObservation(None, False, False))
    Some(id), Some(state) -> {
      use state <- result.map(
        stored_state.read(
          state,
          store.stop(row.stop_requested),
          row.failure_code,
          row.answer,
          row.private_draft,
        )
        |> result.map_error(fn(failure) {
          storage.Defect(stored_state.defect_to_string(failure))
        }),
      )
      let turn = sessions.Turn(id, sessions.domain_state_to_public(state))
      ExecutorObservation(Some(turn), row.claimed, row.late)
    }
    _, _ -> Error(storage.Defect("missing executor turn"))
  }
}

/// Only a bound automated opening can provide context for its successor.
pub fn executor_position(
  tx: pog.Connection,
  session: String,
  turn: String,
) -> Result(#(Bool, Bool, String), storage.Failure) {
  use found <- result.try(
    sql.executor_position(tx, session, turn)
    |> result.map_error(storage.failure),
  )
  case found.rows {
    [row] -> Ok(#(row.waiting, row.latest, row.continuation))
    _ -> Error(storage.Defect("missing automated executor opening"))
  }
}

pub fn active_executor(
  tx: pog.Connection,
  session: String,
  turn: String,
) -> Result(Bool, storage.Failure) {
  use found <- result.map(
    sql.active_executor(tx, session, turn) |> result.map_error(storage.failure),
  )
  found.count == 1
}

/// Lock the current attempt without extending the recipient's claim.
pub fn lock_live_claim(
  tx: pog.Connection,
  session: String,
  turn: String,
) -> Result(Bool, storage.Failure) {
  use found <- result.map(
    sql.lock_live_claim(tx, session, turn) |> result.map_error(storage.failure),
  )
  found.count == 1
}

/// No wake or new turn; both locked claims must still be live on append.
pub const notify_peer = message_postgres.notify_peer

pub fn attach(
  tx: pog.Connection,
  session_id: String,
  turn_id: String,
  text: String,
) -> Result(Option(Int), storage.Failure) {
  use found <- result.map(
    sql.attach(tx, session_id, turn_id, text)
    |> result.map_error(storage.failure),
  )
  list.first(found.rows)
  |> result.map(fn(row) { row.sequence })
  |> option.from_result
}

pub fn withdraw(
  tx: pog.Connection,
  session_id: String,
  sequence: Int,
) -> Result(Nil, storage.Failure) {
  sql.withdraw(tx, session_id, sequence)
  |> result.map_error(storage.failure)
  |> result.replace(Nil)
}

pub fn consumed(
  db: pog.Connection,
  addresses: List(#(String, Int)),
) -> Result(List(#(String, Int)), storage.Failure) {
  let #(sessions, sequences) = list.unzip(addresses)
  use found <- result.map(
    sql.consumed(db, sessions, sequences) |> result.map_error(storage.failure),
  )
  list.map(found.rows, fn(row) { #(row.session_id, row.sequence) })
}
