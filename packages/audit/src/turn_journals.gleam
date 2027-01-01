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
    /// Without `reply.text`, the parts of the answer on its way.
    events: List(audit.Event),
    /// Money that was recorded after the final event.
    late: List(audit.Event),
  )
}

/// By turn id, without the events `reply.text`: a long answer has hundreds and a
/// turn did nothing with them. A turn without other events is not in it. The
/// caller bounds the number of turns.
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
