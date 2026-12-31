//// The reads of private data in the action log. A page asks again every few
//// seconds, so one entry stands for a person, what they read and an hour.

import audit/domain
import audit/find_read/sql
import gleam/json
import gleam/list
import gleam/pair
import gleam/result
import pog
import storage

/// The name of the entry.
pub const name = "data.read"

/// Whether this read of the person is in the log since an hour ago, with the
/// same facts: the team, the scope or the key. Each of them is a code.
pub fn recorded(
  database: pog.Connection,
  person: String,
  target: String,
  facts: List(#(String, String)),
) -> Result(Bool, storage.Failure) {
  let actor = domain.actor_to_text(domain.Person(person))
  let facts = json.object(list.map(facts, pair.map_second(_, json.string)))
  use found <- result.map(
    sql.read_within_hour(database, actor, target, facts)
    |> result.map_error(storage.failure),
  )
  found.rows != []
}
