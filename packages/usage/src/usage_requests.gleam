//// The second public file of the usage module, because `usage` is full: which
//// requests turns paid for.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import storage
import usage/erase_proposals/sql as proposals
import usage/read_requests/sql

pub type Operation {
  Operation(
    request_id: String,
    purpose: String,
    source: String,
    model: String,
    actual_model: Option(String),
    cost_micro: Option(Int),
    held_micro: Int,
  )
}

/// Only the hub identifies the logical request. The usage ledger, not this
/// label, determines whether anything was sent and how much was spent.
pub fn record(
  db: pog.Connection,
  scope: String,
  purpose: String,
  request: String,
  source: String,
  model: String,
) -> Result(Nil, storage.Failure) {
  sql.record_operation(db, scope, purpose, request, source, model)
  |> result.map_error(storage.failure)
  |> result.replace(Nil)
}

/// Whether `record` has seen this request before.
pub fn recorded(
  db: pog.Connection,
  request: String,
) -> Result(Bool, storage.Failure) {
  use found <- result.map(
    sql.operation_recorded(db, request) |> result.map_error(storage.failure),
  )
  list.any(found.rows, fn(row) { row.recorded })
}

pub fn operations(
  db: pog.Connection,
  scope: String,
) -> Result(List(Operation), storage.Failure) {
  use found <- result.map(
    sql.operations(db, scope) |> result.map_error(storage.failure),
  )
  list.map(found.rows, fn(row) {
    let actual = case row.actual_model {
      "" -> None
      name -> Some(name)
    }
    let cost = case row.cost_micro {
      -1 -> None
      micro -> Some(micro)
    }
    Operation(
      row.request_id,
      row.purpose,
      row.source,
      row.model,
      actual,
      cost,
      row.held_micro,
    )
  })
}

/// The paid attempt's actual request id and total tokens, including retries
/// under numbered ids. Cached tokens are already part of the input count.
pub fn charged_attempt(
  database: pog.Connection,
  turn_id: String,
  request_id: String,
) -> Result(Option(#(String, Int)), storage.Failure) {
  use found <- result.map(
    sql.charged_attempt(database, turn_id, request_id)
    |> result.map_error(storage.failure),
  )
  case found.rows {
    [] -> None
    [row, ..] -> Some(#(row.request_id, row.input_tokens + row.output_tokens))
  }
}

/// Requests that were sent, including those that have settled.
pub fn sent_of_turn(
  database: pog.Connection,
  turn_id: String,
) -> Result(List(String), storage.Failure) {
  sql.sent_of_turn(database, turn_id)
  |> result.map(fn(found) { list.map(found.rows, fn(row) { row.request_id }) })
  |> result.map_error(storage.failure)
}

pub fn of_turns(
  database: pog.Connection,
  turn_ids: List(String),
) -> Result(List(String), storage.Failure) {
  sql.requests_of_turns(database, turn_ids)
  |> result.map(fn(found) { list.map(found.rows, fn(row) { row.request_id }) })
  |> result.map_error(storage.failure)
}

/// Forgets the operations of purpose `proposal` of this scope or of these
/// sources, and answers their ids, for `of_turns`.
pub fn take_proposals(
  database: pog.Connection,
  scope: String,
  sources: List(String),
) -> Result(List(String), storage.Failure) {
  proposals.take_proposals(database, scope, sources)
  |> result.map(fn(found) { list.map(found.rows, fn(row) { row.request_id }) })
  |> result.map_error(storage.failure)
}

/// Forgets the operations of purpose `curator` that are at least this many days
/// old, and answers their ids, for `of_turns`.
pub fn take_old_curations(
  database: pog.Connection,
  older_than_days days: Int,
) -> Result(List(String), storage.Failure) {
  proposals.take_old_curations(database, days)
  |> result.map(fn(found) { list.map(found.rows, fn(row) { row.request_id }) })
  |> result.map_error(storage.failure)
}

/// The sources whose newest proposal is at least this many days old.
pub fn quiet_proposals(
  database: pog.Connection,
  older_than_days days: Int,
) -> Result(List(String), storage.Failure) {
  proposals.quiet_proposals(database, days)
  |> result.map(fn(found) { list.map(found.rows, fn(row) { row.source }) })
  |> result.map_error(storage.failure)
}

/// Locks the record of this proposal until the transaction ends; false if it
/// was erased.
pub fn hold_proposal(
  database: pog.Connection,
  request: String,
) -> Result(Bool, storage.Failure) {
  proposals.lock_proposal(database, request)
  |> result.map(fn(found) { found.rows != [] })
  |> result.map_error(storage.failure)
}
