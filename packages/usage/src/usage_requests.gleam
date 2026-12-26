//// The second public file of the usage module, because `usage` is full: which
//// requests turns paid for.

import gleam/list
import gleam/result
import pog
import storage
import usage/read_requests/sql

pub fn of_turns(
  db: pog.Connection,
  turn_ids: List(String),
) -> Result(List(String), storage.Failure) {
  sql.requests_of_turns(db, turn_ids)
  |> result.map(fn(found) { list.map(found.rows, fn(row) { row.request_id }) })
  |> result.map_error(storage.failure)
}
