//// Admission commits before the launcher touches the driver. No operation is
//// tied to the lifetime of a database connection, a claim or an engine.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import sessions/domain
import sessions/sandbox_operation/command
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
  database: pog.Connection,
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
  use transaction, id <- locked(
    database,
    operation_id,
    session_id,
    turn_id,
    refused,
  )
  use saved <- result.try(
    sql.admit(
      transaction,
      id,
      action,
      turn_id,
      session_id,
      claim_number,
      sandbox,
    )
    |> result.map_error(storage.failure),
  )
  case saved.rows {
    [] -> {
      use found <- result.try(
        sql.find_admission(
          transaction,
          id,
          sandbox,
          action,
          turn_id,
          claim_number,
        )
        |> result.map_error(storage.failure),
      )
      case found.rows {
        [] -> refused(transaction)
        _ -> Ok(Unchanged)
      }
    }
    _ -> note(transaction, Admitted) |> result.replace(Changed)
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
  database: pog.Connection,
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
  use transaction, id <- locked(
    database,
    operation_id,
    session_id,
    turn_id,
    refused,
  )
  use closed <- result.try(
    sql.withdraw(
      transaction,
      id,
      action,
      turn_id,
      session_id,
      claim_number,
      sandbox,
    )
    |> result.map_error(storage.failure),
  )
  case closed.rows {
    [] -> {
      // This one was closed before. An open one would have been closed now.
      use found <- result.try(
        sql.find_admission(
          transaction,
          id,
          sandbox,
          action,
          turn_id,
          claim_number,
        )
        |> result.map_error(storage.failure),
      )
      case found.rows {
        [] -> refused(transaction)
        _ -> Ok(Withdrawn)
      }
    }
    _ -> note(transaction, Withdrawn) |> result.replace(Withdrawn)
  }
}

/// Runs a decision about an operation under the locks of its turn, so that an
/// admission and its withdrawal come one after the other.
fn locked(
  database: pog.Connection,
  operation_id: String,
  session_id: String,
  turn_id: String,
  refused: fn(pog.Connection) -> Result(outcome, storage.Failure),
  decide: fn(pog.Connection, String) -> Result(outcome, storage.Failure),
) -> Result(outcome, storage.Failure) {
  use id <- handler.with_id(operation_id, fn() { refused(database) })
  use transaction <- storage.transaction(database, fn(error) { error })
  // Only the locks: the decision reads the claim in a statement of its own.
  use turn <- result.try(
    turns.lock_claim(transaction, turn_id, session_id, 0, 0)
    |> result.map_error(storage.failure),
  )
  use <- bool.lazy_guard(turn.rows == [], fn() { refused(transaction) })
  decide(transaction, id)
}

/// Reserve a second command under the original row lock. A finish that wins
/// first prevents dispatch; one that follows cannot release the hub's hold.
/// Reusing the same child id makes even a concurrent callback one-shot.
fn hold_command(
  database: pog.Connection,
  operation_id: String,
  sandbox: String,
  turn_id: String,
  session_id: String,
  claim_number: Int,
) -> Result(Option(String), storage.Failure) {
  use transaction, id <- locked(
    database,
    operation_id,
    session_id,
    turn_id,
    fn(_) { Ok(None) },
  )
  use locked <- result.try(command.lock(
    transaction,
    id,
    sandbox,
    turn_id,
    claim_number,
  ))
  case locked {
    Some(id) ->
      command.hold(transaction, id, sandbox, turn_id, session_id, claim_number)
    None -> Ok(None)
  }
}

/// A launcher operation of this turn has not acknowledged quiescence yet.
fn unconfirmed(
  db: pog.Connection,
  turn_id: String,
) -> Result(Bool, storage.Failure) {
  use found <- result.map(
    sql.unconfirmed_operation(db, turn_id) |> result.map_error(storage.failure),
  )
  found.rows != []
}

/// `Unchanged` when there is no such open operation: finished before, unknown or
/// not an id.
pub fn finish(
  database: pog.Connection,
  operation_id: String,
) -> Result(Change, storage.Failure) {
  use id <- handler.handle(operation_id)
  use changed <- result.map(
    storage.write(database, sql.finish(_, id))
    |> result.map_error(storage.failure),
  )
  case changed.rows {
    [] -> Unchanged
    _ -> Changed
  }
}

/// Finishes every open operation: the launcher that ran them is gone. The
/// answer is how many.
pub fn finish_all(database: pog.Connection) -> Result(Int, storage.Failure) {
  use changed <- result.map(
    storage.write(database, sql.finish_all) |> result.map_error(storage.failure),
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
pub fn ended(database: pog.Connection) -> Result(List(Ended), storage.Failure) {
  sql.ended_sandboxes(database)
  |> result.map(fn(found) {
    use row <- list.map(found.rows)
    let mark = case row.settled {
      True -> Some(fn(note) { removed(database, row.turn_id, note) })
      False -> None
    }
    Ended(row.turn_id, row.session_id, row.name, mark)
  })
  |> result.map_error(storage.failure)
}

/// Takes the sandbox of this name from its sessions, so that it can be removed:
/// later turns of these sessions get sandboxes of their own. `False` while one
/// of them runs or waits, or an operation is open: nothing changes then.
pub fn release(
  database: pog.Connection,
  name: String,
) -> Result(Bool, storage.Failure) {
  use transaction <- storage.transaction(database, fn(error) { error })
  use _ <- result.try(
    sql.lock_named(transaction, name) |> result.map_error(storage.failure),
  )
  // A new statement, so that it sees turns opened before the lock.
  use used <- result.try(
    sql.named_in_use(transaction, name) |> result.map_error(storage.failure),
  )
  case used.rows {
    [] ->
      sql.release_named(transaction, name)
      |> result.replace(True)
      |> result.map_error(storage.failure)
    _ -> Ok(False)
  }
}

/// The names of the sandboxes with a personal disk, each once.
pub fn personal(
  database: pog.Connection,
) -> Result(List(String), storage.Failure) {
  sql.personal_sandboxes(database)
  |> result.map(fn(found) { list.map(found.rows, fn(row) { row.sandbox_name }) })
  |> result.map_error(storage.failure)
}

fn removed(
  database: pog.Connection,
  turn_id: String,
  note: fn(pog.Connection) -> Result(Nil, storage.Failure),
) -> Result(Nil, storage.Failure) {
  use transaction <- storage.transaction(database, fn(error) { error })
  use marked <- result.try(
    sql.mark_removed(transaction, turn_id) |> result.map_error(storage.failure),
  )
  case marked.rows {
    [] -> Ok(Nil)
    _ -> note(transaction)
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
    /// On success the hub must finish its own id after the callback stops.
    hold_command: fn(pog.Connection, String, String, String, String, Int) ->
      Result(Option(String), storage.Failure),
    /// With the live claim locked in the caller's transaction.
    lock_command: fn(pog.Connection, String, String, String, Int) ->
      Result(Option(String), storage.Failure),
    /// With the original launcher command locked in the same transaction.
    hold_locked: fn(pog.Connection, String, String, String, String, Int) ->
      Result(Option(String), storage.Failure),
    finish: fn(pog.Connection, String) -> Result(Change, storage.Failure),
    ended: fn(pog.Connection) -> Result(List(Ended), storage.Failure),
    /// The sandboxes whose files outlive a turn, for a backup.
    personal: fn(pog.Connection) -> Result(List(String), storage.Failure),
    /// Takes the sandbox of this name from its sessions, unless it is in use.
    release: fn(pog.Connection, String) -> Result(Bool, storage.Failure),
    /// For a restored database: finishes every open operation.
    finish_all: fn(pog.Connection) -> Result(Int, storage.Failure),
    /// The name of the sandbox of one turn, by its id.
    turn_name: fn(String) -> String,
    /// The name of the disk of a task, by a digest of the task.
    task_disk_name: fn(String) -> String,
    unconfirmed: fn(pog.Connection, String) -> Result(Bool, storage.Failure),
  )
}

/// Bound to no connection: every function gets one, or a transaction.
pub const operations =
  Operations(
    admit:,
    withdraw:,
    hold_command:,
    lock_command: command.lock,
    hold_locked: command.hold,
    finish:,
    finish_all:,
    ended:,
    personal:,
    release:,
    turn_name: domain.turn_sandbox_name,
    task_disk_name: domain.task_disk_name,
    unconfirmed:,
  )
