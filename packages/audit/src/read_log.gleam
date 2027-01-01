//// The reads of private data in the action log, and who opened a conversation. A
//// page asks again every few seconds, so one entry stands for a person, what they
//// read or opened and an hour.

import audit/domain
import audit/find_read/sql
import gleam/json
import gleam/list
import gleam/pair
import gleam/result
import pog
import storage

/// The name of the entry of a read.
pub const name = "data.read"

/// The name of the entry of a conversation that was opened.
pub const access = "conversation.access"

/// The name of the entry of the events of a turn that were opened.
pub const stream = "turn.read"

/// Whether this read of the person is in the log since an hour ago, with the
/// same facts: the team, the scope or the key. Each of them is a code.
pub fn recorded(
  database: pog.Connection,
  person: String,
  target: String,
  facts: List(#(String, String)),
) -> Result(Bool, storage.Failure) {
  within_hour(database, name, person, target, facts)
}

/// Whether the person was let into this conversation since an hour ago, to read
/// it or to change something.
pub fn opened(
  database: pog.Connection,
  person: String,
  target: String,
) -> Result(Bool, storage.Failure) {
  within_hour(database, access, person, target, [])
}

/// Whether the person was let into the events of this turn since an hour ago.
pub fn streamed(
  database: pog.Connection,
  person: String,
  target: String,
) -> Result(Bool, storage.Failure) {
  within_hour(database, stream, person, target, [])
}

fn within_hour(
  database: pog.Connection,
  name: String,
  person: String,
  target: String,
  facts: List(#(String, String)),
) -> Result(Bool, storage.Failure) {
  let actor = domain.actor_to_text(domain.Person(person))
  let facts = json.object(list.map(facts, pair.map_second(_, json.string)))
  use found <- result.map(
    sql.read_within_hour(database, actor, target, facts, name)
    |> result.map_error(storage.failure),
  )
  found.rows != []
}
