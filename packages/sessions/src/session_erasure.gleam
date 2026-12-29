//// The second public file of the sessions module, because `sessions` is full:
//// the erasure of conversations. Its functions take many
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
  transaction: pog.Connection,
  session_ids: List(String),
) -> Result(Nil, storage.Failure) {
  sql.lock_erased(transaction, session_ids)
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}

pub fn unfinished(
  database: pog.Connection,
  session_ids: List(String),
) -> Result(List(Unfinished), storage.Failure) {
  sql.unfinished(database, session_ids)
  |> result.map(fn(found) {
    use row <- list.map(found.rows)
    case row.running {
      True -> Running(row.turn_id, row.session_id)
      False -> OperationOpen(row.turn_id)
    }
  })
  |> result.map_error(storage.failure)
}

/// Delete only the given task corrections and affected summaries.
/// Return the turns whose journals actually consumed these messages.
pub fn corrections(
  tx: pog.Connection,
  addresses: List(#(String, Int)),
) -> Result(List(String), storage.Failure) {
  let #(ids, sequences) = list.unzip(addresses)
  use found <- result.try(
    sql.erase_corrections(tx, ids, sequences)
    |> result.map_error(storage.failure),
  )
  use row <- list.try_map(found.rows)
  option.to_result(
    row.turn_id,
    storage.Defect("journaled correction without a turn"),
  )
}

/// Deletes the messages, answers, summaries, turns and the conversations
/// themselves. Turns that run are deleted too: ask `unfinished` first.
pub fn erase(
  transaction: pog.Connection,
  session_ids: List(String),
) -> Result(List(Erased), storage.Failure) {
  sql.erase(transaction, session_ids)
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
  database: pog.Connection,
  older_than_days older_than_days: Int,
  limit limit: Int,
) -> Result(List(String), storage.Failure) {
  sql.quiet(database, older_than_days, limit)
  |> result.map(fn(found) { list.map(found.rows, fn(row) { row.session_id }) })
  |> result.map_error(storage.failure)
}

/// Every conversation that is stored here, for the local user, who has all that
/// are nobody else's.
pub fn all(database: pog.Connection) -> Result(List(String), storage.Failure) {
  sql.all_conversations(database)
  |> result.map(fn(found) { list.map(found.rows, fn(row) { row.session_id }) })
  |> result.map_error(storage.failure)
}

/// Those of the conversations that are stored here.
pub fn known(
  database: pog.Connection,
  session_ids: List(String),
) -> Result(List(String), storage.Failure) {
  sql.known(database, session_ids)
  |> result.map(fn(found) { list.map(found.rows, fn(row) { row.session_id }) })
  |> result.map_error(storage.failure)
}
