//// Why a question also asked the writers of a shared card. Ordinary and
//// older questions have no such scope.

import approvals/request/sql
import gleam/list
import gleam/option.{type Option}
import gleam/result
import pog
import storage

pub type Scope {
  Scope(board: String, principal: String)
}

pub fn read(
  database: pog.Connection,
  request_id: String,
) -> Result(Option(Scope), storage.Failure) {
  use found <- result.map(
    sql.read_scope(database, request_id) |> result.map_error(storage.failure),
  )
  list.first(found.rows)
  |> result.map(fn(row) { Scope(row.board_id, row.principal) })
  |> option.from_result
}

/// Keep the first scope, in the transaction that creates the request.
pub fn keep(
  transaction: pog.Connection,
  request_id: String,
  scope: Scope,
) -> Result(Nil, storage.Failure) {
  sql.keep_scope(transaction, request_id, scope.board, scope.principal)
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}
