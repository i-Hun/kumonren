//// A person's maximum depth. A missing settings row uses the same default
//// as an existing installation with no particular choice.

import autonomy/depth/sql
import gleam/result
import pog
import storage

const default = 1

pub fn read(
  database: pog.Connection,
  person: String,
) -> Result(Int, storage.Failure) {
  use found <- result.try(
    sql.delegation_depth(database, person) |> result.map_error(storage.failure),
  )
  case found.rows {
    [] -> Ok(default)
    [row] -> Ok(row.delegation_depth)
    _ -> Error(storage.Defect("multiple delegation depths for one person"))
  }
}

pub fn set(
  tx: pog.Connection,
  person: String,
  limit: Int,
) -> Result(Nil, storage.Failure) {
  sql.set_delegation_depth(tx, person, limit)
  |> result.map_error(storage.failure)
  |> result.replace(Nil)
}

pub fn lock(
  tx: pog.Connection,
  person: String,
) -> Result(Int, storage.Failure) {
  use found <- result.try(
    sql.lock_delegation_depth(tx, person) |> result.map_error(storage.failure),
  )
  case found.rows {
    [row] -> Ok(row.delegation_depth)
    _ -> Error(storage.Defect("delegation depth not locked"))
  }
}
