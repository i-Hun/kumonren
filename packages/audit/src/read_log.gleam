//// The reads of private data in the action log. A page asks again every few
//// seconds, so one entry stands for a person, an address and an hour.

import audit/domain
import audit/find_read/sql
import gleam/list
import gleam/result
import gleam/string
import pog
import storage

/// The name of the entry.
pub const name = "data.read"

/// The address as the target of an entry. An address that is no code, such as
/// a very long one, keeps only its first part.
pub fn target(path: List(String)) -> String {
  let whole = string.join(path, "/")
  case domain.is_code(whole) {
    True -> whole
    False -> list.first(path) |> result.unwrap("api")
  }
}

/// Whether this read of the person is in the log since an hour ago.
pub fn recorded(
  database: pog.Connection,
  person: String,
  target: String,
) -> Result(Bool, storage.Failure) {
  let actor = domain.actor_to_text(domain.Person(person))
  use found <- result.map(
    sql.read_within_hour(database, actor, target)
    |> result.map_error(storage.failure),
  )
  found.rows != []
}
