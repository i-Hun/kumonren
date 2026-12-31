//// The keys that an operator took from a written agent. As for quarantine,
//// an agent is its registry record: scope and name, not a version.

import gleam/list
import gleam/result
import pog
import skill_hub/withheld_keys/sql
import storage

/// The key and the scope and name of the agent it was taken from.
pub type Withheld {
  Withheld(key: String, scope: String, name: String)
}

pub fn withhold(
  database: pog.Connection,
  withheld: Withheld,
) -> Result(Nil, storage.Failure) {
  sql.withhold(database, withheld.key, withheld.scope, withheld.name)
  |> result.map_error(storage.failure)
  |> result.replace(Nil)
}

/// Gives the key back, as far as the grant of the operator says.
pub fn allow(
  database: pog.Connection,
  withheld: Withheld,
) -> Result(Nil, storage.Failure) {
  sql.allow(database, withheld.key, withheld.scope, withheld.name)
  |> result.map_error(storage.failure)
  |> result.replace(Nil)
}

/// The keys that any of these agents may not use, as pairs of scope and name.
pub fn of(
  database: pog.Connection,
  agents: List(#(String, String)),
) -> Result(List(String), storage.Failure) {
  let #(scopes, names) = list.unzip(agents)
  use found <- result.map(
    sql.of_agents(database, scopes, names) |> result.map_error(storage.failure),
  )
  list.map(found.rows, fn(row) { row.key })
}

pub fn all(
  database: pog.Connection,
) -> Result(List(Withheld), storage.Failure) {
  use found <- result.map(
    sql.list_withheld(database) |> result.map_error(storage.failure),
  )
  list.map(found.rows, fn(row) { Withheld(row.key, row.scope, row.name) })
}
