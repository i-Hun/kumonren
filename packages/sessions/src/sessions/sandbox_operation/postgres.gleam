//// Admission commits before the launcher touches the driver. No operation is
//// tied to the lifetime of a database connection, a claim or an engine.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import sessions/domain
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

/// The sandbox of one ended turn, to be removed. `mark_removed` is there only
/// when no operation is open: otherwise a late call may bring the sandbox back.
pub type Ended {
  Ended(
    turn_id: String,
    name: String,
    mark_removed: Option(fn() -> Result(Nil, storage.Failure)),
  )
}

/// The sandboxes of one turn whose turn ended and that are not marked removed.
pub fn ended(db: pog.Connection) -> Result(List(Ended), storage.Failure) {
  sql.ended_sandboxes(db)
  |> result.map(fn(found) {
    use row <- list.map(found.rows)
    let mark = case row.settled {
      True -> Some(fn() { removed(db, row.turn_id) })
      False -> None
    }
    Ended(row.turn_id, row.name, mark)
  })
  |> result.map_error(storage.failure)
}

fn removed(
  db: pog.Connection,
  turn_id: String,
) -> Result(Nil, storage.Failure) {
  sql.mark_removed(db, turn_id)
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}

pub type Operations {
  Operations(
    admit: fn(pog.Connection, String, String, String, String, String, Int) ->
      Result(Bool, storage.Failure),
    finish: fn(pog.Connection, String) -> Result(Bool, storage.Failure),
    ended: fn(pog.Connection) -> Result(List(Ended), storage.Failure),
    /// The name of the sandbox of one turn, by its id.
    turn_name: fn(String) -> String,
  )
}

pub const operations =
  Operations(admit:, finish:, ended:, turn_name: domain.turn_sandbox_name)
