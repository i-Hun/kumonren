//// Public entry for the cost of many turns at once, for a list. `usage` is the
//// entry for one.

import gleam/dict.{type Dict}
import gleam/list
import gleam/result
import pog
import storage
import usage
import usage/read_turn_cost/postgres

/// By turn id, one query for all. A turn without requests is not in it.
pub fn read(
  db: pog.Connection,
  turn_ids: List(String),
) -> Result(Dict(String, usage.TurnCost), storage.Failure) {
  use found <- result.map(postgres.turn_costs(db, turn_ids))
  list.map(found, fn(row) { #(row.0, usage.TurnCost(row.1, row.2)) })
  |> dict.from_list
}
