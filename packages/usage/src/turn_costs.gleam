//// Public entry for the cost of many turns at once, for a list. `usage` is the
//// entry for one.

import gleam/dict.{type Dict}
import gleam/result
import pog
import storage
import usage

/// By turn id, one query for all. A turn without requests is not in it.
pub fn read(
  db: pog.Connection,
  turn_ids: List(String),
) -> Result(Dict(String, usage.TurnCost), storage.Failure) {
  use found <- result.map(usage.turn_costs(db, turn_ids))
  dict.from_list(found)
}
