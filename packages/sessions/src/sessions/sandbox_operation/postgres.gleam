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
  use tx, id <- locked(db, operation_id, turn_id, refused)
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

/// The launcher did not hear whether it was admitted, so it did not call the
/// driver. `True` says that the operation is closed now and that no admission
/// under its id can follow. `note` works as in `admit`, and a repeat of a
/// withdrawal calls nothing.
pub fn withdraw(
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
  use tx, id <- locked(db, operation_id, turn_id, refused)
  use closed <- result.try(
    sql.withdraw(tx, id, action, turn_id, session_id, claim_number, sandbox)
    |> result.map_error(storage.failure),
  )
  case closed.rows {
    [] -> {
      // This one was closed before. An open one would have been closed now.
      use found <- result.try(
        sql.find_admission(tx, id, sandbox, action, turn_id, claim_number)
        |> result.map_error(storage.failure),
      )
      case found.rows {
        [] -> refused(tx)
        _ -> Ok(True)
      }
    }
    _ -> note(tx, True) |> result.replace(True)
  }
}

/// Runs a decision about an operation under the locks of its turn, so that an
/// admission and its withdrawal come one after the other.
fn locked(
  db: pog.Connection,
  operation_id: String,
  turn_id: String,
  refused: fn(pog.Connection) -> Result(Bool, storage.Failure),
  decide: fn(pog.Connection, String) -> Result(Bool, storage.Failure),
) -> Result(Bool, storage.Failure) {
  use <- bool.lazy_guard(!handler.valid(operation_id), fn() { refused(db) })
  use id <- handler.handle(operation_id)
  use tx <- storage.transaction(db, fn(error) { error })
  use parent <- result.try(
    turns.lock_parent(tx, turn_id) |> result.map_error(storage.failure),
  )
  use <- bool.lazy_guard(parent.rows == [], fn() { refused(tx) })
  use turn <- result.try(
    turns.lock_turn(tx, turn_id) |> result.map_error(storage.failure),
  )
  use <- bool.lazy_guard(turn.rows == [], fn() { refused(tx) })
  decide(tx, id)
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

/// Finishes every open operation: the launcher that ran them is gone. The
/// answer is how many.
pub fn finish_all(db: pog.Connection) -> Result(Int, storage.Failure) {
  use changed <- result.map(
    sql.finish_all(db) |> result.map_error(storage.failure),
  )
  changed.count
}

/// The sandbox of one ended turn, to be removed. `mark_removed` is there only
/// when no operation is open: otherwise a late call may bring the sandbox back.
pub type Ended {
  Ended(
    turn_id: String,
    session_id: String,
    name: String,
    mark_removed: Option(Mark),
  )
}

/// Marks the sandbox as removed. `note` runs in the same transaction, only when
/// the mark is new: both are stored or neither.
pub type Mark =
  fn(fn(pog.Connection) -> Result(Nil, storage.Failure)) ->
    Result(Nil, storage.Failure)

/// The sandboxes of one turn whose turn ended and that are not marked removed.
pub fn ended(db: pog.Connection) -> Result(List(Ended), storage.Failure) {
  sql.ended_sandboxes(db)
  |> result.map(fn(found) {
    use row <- list.map(found.rows)
    let mark = case row.settled {
      True -> Some(fn(note) { removed(db, row.turn_id, note) })
      False -> None
    }
    Ended(row.turn_id, row.session_id, row.name, mark)
  })
  |> result.map_error(storage.failure)
}

/// The names of the sandboxes with a personal disk, each once.
pub fn personal(db: pog.Connection) -> Result(List(String), storage.Failure) {
  sql.personal_sandboxes(db)
  |> result.map(fn(found) { list.map(found.rows, fn(row) { row.sandbox_name }) })
  |> result.map_error(storage.failure)
}

fn removed(
  db: pog.Connection,
  turn_id: String,
  note: fn(pog.Connection) -> Result(Nil, storage.Failure),
) -> Result(Nil, storage.Failure) {
  use tx <- storage.transaction(db, fn(error) { error })
  use marked <- result.try(
    sql.mark_removed(tx, turn_id) |> result.map_error(storage.failure),
  )
  case marked.rows {
    [] -> Ok(Nil)
    _ -> note(tx)
  }
}

pub type Operations {
  Operations(
    admit: fn(
      pog.Connection,
      String,
      String,
      String,
      String,
      String,
      Int,
      fn(pog.Connection, Bool) -> Result(Nil, storage.Failure),
    ) -> Result(Bool, storage.Failure),
    withdraw: fn(
      pog.Connection,
      String,
      String,
      String,
      String,
      String,
      Int,
      fn(pog.Connection, Bool) -> Result(Nil, storage.Failure),
    ) -> Result(Bool, storage.Failure),
    finish: fn(pog.Connection, String) -> Result(Bool, storage.Failure),
    ended: fn(pog.Connection) -> Result(List(Ended), storage.Failure),
    /// The sandboxes whose files outlive a turn, for a backup.
    personal: fn(pog.Connection) -> Result(List(String), storage.Failure),
    /// For a restored database: finishes every open operation.
    finish_all: fn(pog.Connection) -> Result(Int, storage.Failure),
    /// The name of the sandbox of one turn, by its id.
    turn_name: fn(String) -> String,
  )
}

pub const operations =
  Operations(
    admit:,
    withdraw:,
    finish:,
    finish_all:,
    ended:,
    personal:,
    turn_name: domain.turn_sandbox_name,
  )
