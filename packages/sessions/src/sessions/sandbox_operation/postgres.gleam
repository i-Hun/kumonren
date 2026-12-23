//// Admission commits before the launcher touches the driver. No operation is
//// tied to the lifetime of a database connection, a claim or an engine.

import gleam/bool
import gleam/result
import pog
import sessions/sandbox_operation/handler
import sessions/sandbox_operation/sql
import sessions/sql as turns
import storage

pub fn admit(
  db: pog.Connection,
  operation_id: String,
  sandbox: String,
  action: String,
  turn_id: String,
  session_id: String,
  claim_number: Int,
) -> Result(Bool, storage.Failure) {
  use id <- handler.handle(operation_id)
  use tx <- storage.transaction(db, fn(error) { error })
  use parent <- result.try(
    turns.lock_parent(tx, turn_id) |> result.map_error(storage.failure),
  )
  use <- bool.guard(parent.rows == [], Ok(False))
  use locked <- result.try(
    turns.lock_turn(tx, turn_id) |> result.map_error(storage.failure),
  )
  use <- bool.guard(locked.rows == [], Ok(False))
  use saved <- result.map(
    sql.admit(tx, id, action, turn_id, session_id, claim_number, sandbox)
    |> result.map_error(storage.failure),
  )
  saved.rows != []
}

pub fn finish(
  db: pog.Connection,
  operation_id: String,
) -> Result(Bool, storage.Failure) {
  use id <- handler.handle(operation_id)
  use changed <- result.map(
    sql.finish(db, id) |> result.map_error(storage.failure),
  )
  changed.rows != []
}
