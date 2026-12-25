//// The second public file of the sessions module, because `sessions` is full:
//// the erasure of conversations (ADR-0103). Its functions take many
//// conversations, and those that change something a transaction.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import sessions/erase/sql
import storage

/// A turn that keeps its conversation from being erased: it still runs, or it
/// has a sandbox operation that is open.
pub type Unfinished {
  Running(turn_id: String, session_id: String)
  OperationOpen(turn_id: String)
}

/// A turn that was erased, and its own sandbox if that was not removed yet.
pub type Erased {
  Erased(turn_id: String, sandbox: Option(String))
}

/// Until the transaction ends no message and no turn comes to these
/// conversations.
pub fn lock(
  tx: pog.Connection,
  session_ids: List(String),
) -> Result(Nil, storage.Failure) {
  sql.lock_erased(tx, session_ids)
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}

pub fn unfinished(
  db: pog.Connection,
  session_ids: List(String),
) -> Result(List(Unfinished), storage.Failure) {
  sql.unfinished(db, session_ids)
  |> result.map(fn(found) {
    use row <- list.map(found.rows)
    case row.running {
      True -> Running(row.turn_id, row.session_id)
      False -> OperationOpen(row.turn_id)
    }
  })
  |> result.map_error(storage.failure)
}

/// Deletes the messages, answers, summaries, turns and the conversations
/// themselves. Turns that run are deleted too: ask `unfinished` first.
pub fn erase(
  tx: pog.Connection,
  session_ids: List(String),
) -> Result(List(Erased), storage.Failure) {
  sql.erase(tx, session_ids)
  |> result.map(fn(found) {
    use row <- list.map(found.rows)
    let sandbox = case row.disk {
      "" -> None
      name -> Some(name)
    }
    Erased(row.turn_id, sandbox)
  })
  |> result.map_error(storage.failure)
}

/// Conversations that have had no message and no answer for this many days and
/// have no turn that runs.
pub fn quiet(
  db: pog.Connection,
  older_than_days older_than_days: Int,
  limit limit: Int,
) -> Result(List(String), storage.Failure) {
  sql.quiet(db, older_than_days, limit)
  |> result.map(fn(found) { list.map(found.rows, fn(row) { row.session_id }) })
  |> result.map_error(storage.failure)
}

/// Every conversation that is stored here, for the local user, who has all that
/// are nobody else's.
pub fn all(db: pog.Connection) -> Result(List(String), storage.Failure) {
  sql.all_conversations(db)
  |> result.map(fn(found) { list.map(found.rows, fn(row) { row.session_id }) })
  |> result.map_error(storage.failure)
}

/// Those of the conversations that are stored here.
pub fn known(
  db: pog.Connection,
  session_ids: List(String),
) -> Result(List(String), storage.Failure) {
  sql.known(db, session_ids)
  |> result.map(fn(found) { list.map(found.rows, fn(row) { row.session_id }) })
  |> result.map_error(storage.failure)
}
