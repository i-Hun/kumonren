//// What a person takes back or asks to shorten in a conversation. Nothing is
//// deleted: the transcript keeps every message.

import gleam/bool
import gleam/list
import gleam/result
import gleam/string
import pog
import sessions.{type Refusal, InvalidRequestKey, StoreDefect, TryAgain}
import sessions/rewind/sql
import sessions/values
import storage

pub type Undo {
  /// The text of the first removed message with its corrections.
  Undone(text: String)
  NothingToUndo
  /// A turn goes on or a message waits.
  UndoBusy
}

pub type Compaction {
  CompactionAsked
  NothingToCompact
  CompactionBusy
}

/// Removes the last exchange from what the agent sees. The same `key` removes
/// it once. A session that was never written has nothing to remove.
pub fn undo(
  database: pog.Connection,
  session_id session_id: String,
  key key: String,
) -> Result(Undo, Refusal) {
  use <- bool.guard(!values.is_id(key), Error(InvalidRequestKey))
  result.map_error(taken_back(database, session_id, key), refused)
}

fn taken_back(
  database: pog.Connection,
  session_id: String,
  key: String,
) -> Result(Undo, storage.Failure) {
  use transaction <- storage.transaction(database, fn(failure) { failure })
  use _ <- locked(transaction, session_id, NothingToUndo)
  use earlier <- result.try(undone(transaction, session_id, key))
  case earlier {
    Undone(..) | UndoBusy -> Ok(earlier)
    NothingToUndo -> {
      use running <- result.try(busy(transaction, session_id))
      case running {
        True -> Ok(UndoBusy)
        False -> {
          use _ <- result.try(
            sql.undo(transaction, session_id, key)
            |> result.map_error(storage.failure),
          )
          undone(transaction, session_id, key)
        }
      }
    }
  }
}

pub fn restore(
  database: pog.Connection,
  session_id session_id: String,
  key key: String,
) -> Result(Nil, Refusal) {
  sql.restore(database, session_id, key)
  |> result.map_error(fn(error) { refused(storage.failure(error)) })
  |> result.replace(Nil)
}

/// The next turn starts with a summary of the exchanges so far.
pub fn compact(
  database: pog.Connection,
  session_id session_id: String,
) -> Result(Compaction, Refusal) {
  result.map_error(asked_to_compact(database, session_id), refused)
}

fn asked_to_compact(
  database: pog.Connection,
  session_id: String,
) -> Result(Compaction, storage.Failure) {
  use transaction <- storage.transaction(database, fn(failure) { failure })
  use _ <- locked(transaction, session_id, NothingToCompact)
  use running <- result.try(busy(transaction, session_id))
  case running {
    True -> Ok(CompactionBusy)
    False -> {
      use asked <- result.map(
        sql.compact(transaction, session_id)
        |> result.map_error(storage.failure),
      )
      case asked.rows {
        [] -> NothingToCompact
        [_, ..] -> CompactionAsked
      }
    }
  }
}

/// Forgets the request for a summary that could not be made.
pub fn drop_compaction(
  database: pog.Connection,
  session_id session_id: String,
) -> Result(Nil, Refusal) {
  sql.drop_compaction(database, session_id)
  |> result.map_error(fn(error) { refused(storage.failure(error)) })
  |> result.replace(Nil)
}

fn refused(failure: storage.Failure) -> Refusal {
  case failure {
    storage.Unavailable -> TryAgain
    storage.Constraint(name:) -> StoreDefect(name)
    storage.Defect(detail:) -> StoreDefect(detail)
  }
}

fn locked(
  transaction: pog.Connection,
  session_id: String,
  missing: a,
  next: fn(Nil) -> Result(a, storage.Failure),
) -> Result(a, storage.Failure) {
  use found <- result.try(
    sql.lock_session(transaction, session_id)
    |> result.map_error(storage.failure),
  )
  case found.rows {
    [] -> Ok(missing)
    [_, ..] -> next(Nil)
  }
}

fn undone(
  transaction: pog.Connection,
  session_id: String,
  key: String,
) -> Result(Undo, storage.Failure) {
  use found <- result.map(
    sql.undone(transaction, session_id, key)
    |> result.map_error(storage.failure),
  )
  case found.rows {
    [] -> NothingToUndo
    [row, ..] ->
      Undone(string.join(list.prepend(row.corrections, row.body), "\n"))
  }
}

fn busy(
  transaction: pog.Connection,
  session_id: String,
) -> Result(Bool, storage.Failure) {
  use found <- result.map(
    sql.busy(transaction, session_id) |> result.map_error(storage.failure),
  )
  case found.rows {
    [row, ..] -> row.busy
    [] -> False
  }
}
