//// Admission commits before the launcher touches the driver. No operation is
//// tied to the lifetime of a database connection, a claim or an engine.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import sessions/domain
import sessions/sandbox_operation/handler.{type Change, Changed, Unchanged}
import sessions/sandbox_operation/sql
import sessions/sql as turns
import storage

/// What became of a new operation, for the note about it.
pub type Admission {
  Admitted
  Refused
}

/// `note` runs in the transaction of the decision: `Admitted` for a new
/// admission, stored together with what it writes or not at all, and `Refused`
/// for a refusal. A repeat of a stored admission is neither and calls nothing.
/// The answer is `Changed` only for a new admission.
pub fn admit(
  db: pog.Connection,
  operation_id: String,
  sandbox: String,
  action: String,
  turn_id: String,
  session_id: String,
  claim_number: Int,
  note: fn(pog.Connection, Admission) -> Result(Nil, storage.Failure),
) -> Result(Change, storage.Failure) {
  let refused = fn(connection) {
    note(connection, Refused) |> result.replace(Unchanged)
  }
  use tx, id <- locked(db, operation_id, session_id, turn_id, refused)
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
        _ -> Ok(Unchanged)
      }
    }
    _ -> note(tx, Admitted) |> result.replace(Changed)
  }
}

/// Whether the operation is now closed, not whether this call closed it.
pub type Withdrawal {
  Withdrawn
  WithdrawalRefused
}

/// The launcher did not hear whether it was admitted, so it did not call the
/// driver. `Withdrawn` says that the operation is closed now and that no
/// admission under its id can follow. A repeat calls no `note`.
pub fn withdraw(
  db: pog.Connection,
  operation_id: String,
  sandbox: String,
  action: String,
  turn_id: String,
  session_id: String,
  claim_number: Int,
  note: fn(pog.Connection, Withdrawal) -> Result(Nil, storage.Failure),
) -> Result(Withdrawal, storage.Failure) {
  let refused = fn(connection) {
    note(connection, WithdrawalRefused) |> result.replace(WithdrawalRefused)
  }
  use tx, id <- locked(db, operation_id, session_id, turn_id, refused)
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
        _ -> Ok(Withdrawn)
      }
    }
    _ -> note(tx, Withdrawn) |> result.replace(Withdrawn)
  }
}

/// Runs a decision about an operation under the locks of its turn, so that an
/// admission and its withdrawal come one after the other.
fn locked(
  db: pog.Connection,
  operation_id: String,
  session_id: String,
  turn_id: String,
  refused: fn(pog.Connection) -> Result(outcome, storage.Failure),
  decide: fn(pog.Connection, String) -> Result(outcome, storage.Failure),
) -> Result(outcome, storage.Failure) {
  use id <- handler.with_id(operation_id, fn() { refused(db) })
  use tx <- storage.transaction(db, fn(error) { error })
  // Only the locks: the decision reads the claim in a statement of its own.
  use turn <- result.try(
    turns.lock_claim(tx, turn_id, session_id, 0, 0)
    |> result.map_error(storage.failure),
  )
  use <- bool.lazy_guard(turn.rows == [], fn() { refused(tx) })
  decide(tx, id)
}

/// `Unchanged` when there is no such open operation: finished before, unknown or
/// not an id.
pub fn finish(
  db: pog.Connection,
  operation_id: String,
) -> Result(Change, storage.Failure) {
  use id <- handler.handle(operation_id)
  use changed <- result.map(
    sql.finish(db, id) |> result.map_error(storage.failure),
  )
  case changed.rows {
    [] -> Unchanged
    _ -> Changed
  }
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

/// What the application may do with operations, as one value for the public
/// file.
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
      fn(pog.Connection, Admission) -> Result(Nil, storage.Failure),
    ) -> Result(Change, storage.Failure),
    withdraw: fn(
      pog.Connection,
      String,
      String,
      String,
      String,
      String,
      Int,
      fn(pog.Connection, Withdrawal) -> Result(Nil, storage.Failure),
    ) -> Result(Withdrawal, storage.Failure),
    finish: fn(pog.Connection, String) -> Result(Change, storage.Failure),
    ended: fn(pog.Connection) -> Result(List(Ended), storage.Failure),
    /// The sandboxes whose files outlive a turn, for a backup.
    personal: fn(pog.Connection) -> Result(List(String), storage.Failure),
    /// For a restored database: finishes every open operation.
    finish_all: fn(pog.Connection) -> Result(Int, storage.Failure),
    /// The name of the sandbox of one turn, by its id.
    turn_name: fn(String) -> String,
  )
}

/// Bound to no connection: every function gets one, or a transaction.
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
