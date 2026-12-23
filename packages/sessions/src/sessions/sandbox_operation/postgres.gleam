//// Admission commits before the launcher touches the driver. No operation is
//// tied to the lifetime of a database connection, a claim or an engine.

import gleam/bool
import gleam/result
import pog
import sessions/sandbox_operation/handler
import sessions/sandbox_operation/sql
import sessions/sql as turns
import storage

/// `note` runs in the transaction of the decision: `True` for a new admission,
/// stored together with what it writes or not at all, and `False` for a
/// refusal. A repeat of a stored admission is neither and calls nothing.
pub fn admit(
  db: pog.Connection,
  operation_id: String,
  sandbox: String,
  action: String,
  turn_id: String,
  session_id: String,
  claim_number: Int,
  note: fn(pog.Connection, Bool) -> Result(Nil, storage.Failure),
) -> Result(Bool, storage.Failure) {
  let refused = fn(connection) {
    note(connection, False) |> result.replace(False)
  }
  use <- bool.lazy_guard(!handler.valid(operation_id), fn() { refused(db) })
  use id <- handler.handle(operation_id)
  use tx <- storage.transaction(db, fn(error) { error })
  use parent <- result.try(
    turns.lock_parent(tx, turn_id) |> result.map_error(storage.failure),
  )
  use <- bool.lazy_guard(parent.rows == [], fn() { refused(tx) })
  use locked <- result.try(
    turns.lock_turn(tx, turn_id) |> result.map_error(storage.failure),
  )
  use <- bool.lazy_guard(locked.rows == [], fn() { refused(tx) })
  use saved <- result.try(
    sql.admit(tx, id, action, turn_id, session_id, claim_number, sandbox)
    |> result.map_error(storage.failure),
  )
  case saved.rows {
    [] -> {
      use found <- result.try(
        sql.find_admission(tx, id, sandbox, action, turn_id, claim_number)
        |> result.map_error(storage.failure),
      )
      case found.rows {
        [] -> refused(tx)
        _ -> Ok(False)
      }
    }
    _ -> note(tx, True) |> result.replace(True)
  }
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
