//// Public entry for the questions to people of many turns at once, for a list. `approvals` is the entry for one.

import approvals/open/postgres
import gleam/dict.{type Dict}
import gleam/list
import gleam/result
import pog
import storage

pub type Open {
  Open(request_id: String, tool: String)
}

/// By turn id, one query for all. A turn that waits for nobody is not in it.
pub fn open(
  database: pog.Connection,
  turn_ids: List(String),
) -> Result(Dict(String, Open), storage.Failure) {
  use found <- result.map(postgres.open(database, turn_ids))
  list.map(found, fn(row) { #(row.0, Open(row.1, row.2)) })
  |> dict.from_list
}

/// Those of these requests whose yes was used.
pub const used = postgres.used
