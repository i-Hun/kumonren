//// Public entry for the journals of many turns, each read in one query.
//// `audit.events` and `audit.late_events` are the entry for one turn.

import audit
import audit/read_turn/postgres
import gleam/dict.{type Dict}
import gleam/list
import gleam/result
import pog
import storage

pub type Journal {
  Journal(
    events: List(audit.Event),
    /// Money that was recorded after the final event.
    late: List(audit.Event),
  )
}

/// By turn id. A turn without events is not in it.
pub fn read(
  database: pog.Connection,
  turn_ids: List(String),
) -> Result(Dict(String, Journal), storage.Failure) {
  use found <- result.map(postgres.read_many(database, turn_ids))
  use _, #(events, late) <- dict.map_values(found)
  let public = list.map(_, fn(recorded) {
    audit.domain_recorded_to_public(recorded).event
  })
  Journal(public(events), public(late))
}
