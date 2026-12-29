//// An operator binds a card to one opaque operation, or the owner gives a card
//// a standing change whose operation the card's own attempt completes. Only the
//// current live attempt can use it. Neither the operation nor its recovery state
//// is a grant.

import gleam/bool
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import storage
import tasks/changes/sql
import tasks/sql as shared

pub type Binding {
  Binding(
    task: String,
    operation: String,
    version: Int,
    state: String,
    worker: String,
    model: Option(String),
    /// The owner's standing change. `operation` is empty until it is completed.
    standing: Option(String),
  )
}

pub type Failure {
  Conflict
  Unavailable
  Broken
}

/// Replaying the exact operation returns its latest state without resetting it.
pub fn pin(
  db: pog.Connection,
  board: String,
  task: String,
  operation: String,
) -> Result(Binding, Failure) {
  use tx <- locked(db, board, task)
  use _ <- result.try(query(sql.pin_change(tx, task, operation)))
  use binding <- result.try(read(tx, board, task))
  case binding.operation == operation {
    True -> Ok(binding)
    False -> Error(Conflict)
  }
}

/// No selection by a caller: the board must have exactly one live pin.
pub fn current(db: pog.Connection, board: String) -> Result(Binding, Failure) {
  read(db, board, "")
}

/// The standing card whose current attempt is this turn, if any.
pub fn of_attempt(
  db: pog.Connection,
  board: String,
  session: String,
  turn: String,
) -> Result(Option(Binding), Failure) {
  use found <- result.try(query(sql.attempt_change(db, board, session, turn)))
  case found.rows {
    [] -> Ok(None)
    [row] -> read(db, board, row.task_id) |> result.map(Some)
    _ -> Error(Conflict)
  }
}

/// `of_attempt` inside the caller's send transaction, fenced like
/// `lock_current`.
pub fn lock_attempt(
  tx: pog.Connection,
  board: String,
  session: String,
  turn: String,
) -> Result(Option(Binding), Failure) {
  use _ <- result.try(query(shared.lock_board(tx, board)))
  use before <- result.try(of_attempt(tx, board, session, turn))
  case before {
    None -> Ok(None)
    Some(card) -> {
      use _ <- result.try(query(shared.lock_task(tx, board, card.task)))
      of_attempt(tx, board, session, turn)
    }
  }
}

/// Pins the operation of a standing card. Only the first call does.
pub fn complete(
  db: pog.Connection,
  board: String,
  task: String,
  operation: String,
) -> Result(Binding, Failure) {
  use tx <- locked(db, board, task)
  use done <- result.try(query(sql.complete_change(tx, task, operation)))
  case done.count {
    1 -> read(tx, board, task)
    _ -> Error(Conflict)
  }
}

/// Within the caller's send transaction, fence release, reclaim and new pins
/// until the approval is consumed. Check the lease after waiting for the row.
pub fn lock_current(
  tx: pog.Connection,
  board: String,
) -> Result(Binding, Failure) {
  use _ <- result.try(query(shared.lock_board(tx, board)))
  use before <- result.try(current(tx, board))
  use _ <- result.try(query(shared.lock_task(tx, board, before.task)))
  use after <- result.try(current(tx, board))
  case before.task == after.task {
    True -> Ok(after)
    False -> Error(Conflict)
  }
}

/// A CAS succeeds only for the same live, unambiguous binding. Read the board
/// again before commit: a second task may have been pinned since `current`.
pub fn save(
  db: pog.Connection,
  board: String,
  task: String,
  version: Int,
  state: String,
) -> Result(Binding, Failure) {
  use tx <- locked(db, board, task)
  use saved <- result.try(query(sql.save_change(tx, task, version, state)))
  case saved.count {
    1 -> {
      use binding <- result.try(read(tx, board, task))
      use <- bool.guard(binding.standing != None, Ok(binding))
      use only <- result.try(current(tx, board))
      case only.task == task {
        True -> Ok(binding)
        False -> Error(Conflict)
      }
    }
    _ -> Error(Conflict)
  }
}

fn read(
  db: pog.Connection,
  board: String,
  task: String,
) -> Result(Binding, Failure) {
  use found <- result.try(query(sql.read_change(db, board, task)))
  case found.rows {
    [row] ->
      Ok(
        Binding(
          row.task_id,
          row.change_operation,
          row.change_version,
          row.change_state,
          row.worker_id,
          row.model,
          case row.change_standing {
            "" -> None
            standing -> Some(standing)
          },
        ),
      )
    _ -> Error(Conflict)
  }
}

// Check the live lease after waiting for the task lock. A refusal rolls the
// whole decision back, including a first pin on a task that is no longer live.
fn locked(
  db: pog.Connection,
  board: String,
  task: String,
  run: fn(pog.Connection) -> Result(Binding, Failure),
) -> Result(Binding, Failure) {
  use tx <- storage.transaction(db, on_failure: failure)
  // Serialize new pins with the board-wide ambiguity check in save.
  use _ <- result.try(query(shared.lock_board(tx, board)))
  use locked <- result.try(query(shared.lock_task(tx, board, task)))
  case locked.count {
    1 -> run(tx)
    _ -> Error(Conflict)
  }
}

fn query(outcome: Result(a, pog.QueryError)) -> Result(a, Failure) {
  result.map_error(outcome, fn(error) { failure(storage.failure(error)) })
}

fn failure(error: storage.Failure) -> Failure {
  case error {
    storage.Unavailable -> Unavailable
    storage.Constraint(..) | storage.Defect(..) -> Broken
  }
}
