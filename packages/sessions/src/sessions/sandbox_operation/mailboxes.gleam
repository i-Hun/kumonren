//// The exact script mailboxes left on a sandbox after a turn ends.

import gleam/bool
import gleam/list
import gleam/result
import pog
import sessions/sandbox_operation/sql
import storage

pub type Mailbox {
  Mailbox(turn_id: String, sandbox_name: String, path: String)
}

fn remember(
  tx: pog.Connection,
  turn_id: String,
  paths: List(String),
) -> Result(Nil, storage.Failure) {
  use <- bool.guard(paths == [], Ok(Nil))
  sql.remember_script_mailboxes(tx, turn_id, paths)
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}

fn due(database: pog.Connection) -> Result(List(Mailbox), storage.Failure) {
  use selected <- result.map(
    storage.write(database, sql.due_script_mailboxes)
    |> result.map_error(storage.failure),
  )
  list.map(selected.rows, fn(row) {
    Mailbox(row.turn_id, row.sandbox_name, row.mailbox_path)
  })
}

fn parked(database: pog.Connection) -> Result(List(String), storage.Failure) {
  use found <- result.map(
    sql.parked_script_sandboxes(database)
    |> result.map_error(storage.failure),
  )
  list.map(found.rows, fn(row) { row.sandbox_name })
}

fn forget(
  database: pog.Connection,
  mailbox: Mailbox,
) -> Result(Nil, storage.Failure) {
  storage.write(database, sql.forget_script_mailbox(
    _,
    mailbox.turn_id,
    mailbox.sandbox_name,
    mailbox.path,
  ))
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}

pub type Queue {
  Queue(
    /// Register with the assistant journal event, under the live turn lock.
    remember: fn(pog.Connection, String, List(String)) ->
      Result(Nil, storage.Failure),
    /// Set aside a batch for attempted cleanup, without keeping locks open.
    due: fn(pog.Connection) -> Result(List(Mailbox), storage.Failure),
    /// Only after confirmed cleanup or known absence of that sandbox.
    forget: fn(pog.Connection, Mailbox) -> Result(Nil, storage.Failure),
    /// The sandboxes where a program of a waiting turn may still live.
    parked: fn(pog.Connection) -> Result(List(String), storage.Failure),
  )
}

pub const queue = Queue(remember:, due:, forget:, parked:)
