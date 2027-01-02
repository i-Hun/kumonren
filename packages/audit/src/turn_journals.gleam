//// Public entry for what the journals tell of the steps of turns.
//// `audit.events` and `audit.late_events` are the entry for a whole journal.

import audit
import audit/list_steps/postgres
import gleam/dict.{type Dict}
import gleam/option.{type Option}
import gleam/result
import pog
import storage

/// An event with what a list of steps shows of it. A text is empty where the
/// event has no such fact: `model` is the one that answered or else the one that
/// was asked, `subject` a document or a tool.
pub type Event {
  Event(
    sequence: Int,
    kind: String,
    request_id: String,
    model: String,
    subject: String,
    person: String,
  )
}

pub type Journal {
  Journal(
    /// The events of the kinds that were asked for, in order. Money that was
    /// recorded after the final event goes on with the numbers after it.
    events: List(Event),
    /// The number of the final event, `None` while the turn goes on.
    final: Option(Int),
  )
}

/// The events of these kinds of one turn.
pub fn read(
  database: pog.Connection,
  turn_id: String,
  kinds: List(String),
) -> Result(Journal, storage.Failure) {
  use #(events, final) <- result.map(postgres.read(
    database,
    turn_id,
    kinds,
    Event,
  ))
  Journal(events:, final:)
}

/// By turn id the number of events of these kinds. A turn without one is absent.
pub const count = postgres.count

/// By turn id the first event of this kind. A turn without one is absent.
pub fn first(
  database: pog.Connection,
  turn_ids: List(String),
  kind: String,
) -> Result(Dict(String, audit.Recorded), storage.Failure) {
  use found <- result.map(postgres.first(database, turn_ids, kind))
  dict.map_values(found, fn(_, event) { audit.domain_recorded_to_public(event) })
}

/// By turn id the models that answered, in the order of their first answer, and
/// whether the id of one of the requests that they answered fits `pattern`.
pub const models = postgres.models
