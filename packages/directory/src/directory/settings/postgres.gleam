//// Keeps the settings of the directory in PostgreSQL.

import directory/settings/sql
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/time/timestamp.{type Timestamp}
import pog
import storage

/// What an administrator set in the web UI.
pub type Settings {
  Settings(
    /// The claim of an ID token that holds what the directory knows a person by.
    claim: String,
    /// `group=scope:role`.
    role_groups: List(String),
    allowed_groups: List(String),
    /// 0 before they are stored.
    revision: Int,
  )
}

/// A key of the directory. Only its digest is known.
pub type Key {
  Key(id: String, digest: String, created_at: Timestamp)
}

pub fn read(
  database: pog.Connection,
) -> Result(Option(Settings), storage.Failure) {
  use found <- result.map(
    sql.read_settings(database) |> result.map_error(storage.failure),
  )
  list.first(found.rows)
  |> option.from_result
  |> option.map(fn(row) {
    Settings(
      claim: row.claim,
      role_groups: row.role_groups,
      allowed_groups: row.allowed_groups,
      revision: row.revision,
    )
  })
}

/// The new revision, or `None` when the stored one is not that of `settings`.
pub fn save(
  database: pog.Connection,
  settings: Settings,
) -> Result(Option(Int), storage.Failure) {
  let Settings(claim:, role_groups:, allowed_groups:, revision:) = settings
  sql.save_settings(database, revision, claim, role_groups, allowed_groups)
  |> result.map(fn(saved) {
    case saved.rows {
      [row, ..] -> Some(row.revision)
      [] -> None
    }
  })
  |> result.map_error(storage.failure)
}

/// Whether these settings were still there.
pub fn drop(
  database: pog.Connection,
  revision: Int,
) -> Result(Bool, storage.Failure) {
  sql.drop_settings(database, revision)
  |> result.map(fn(dropped) { dropped.rows != [] })
  |> result.map_error(storage.failure)
}

pub fn keys(database: pog.Connection) -> Result(List(Key), storage.Failure) {
  use found <- result.map(
    sql.list_keys(database) |> result.map_error(storage.failure),
  )
  use row <- list.map(found.rows)
  Key(id: row.id, digest: row.digest, created_at: row.created_at)
}

pub fn add_key(
  database: pog.Connection,
  id: String,
  digest: String,
) -> Result(Nil, storage.Failure) {
  sql.add_key(database, id, digest)
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}

/// Whether there was such a key.
pub fn remove_key(
  database: pog.Connection,
  id: String,
) -> Result(Bool, storage.Failure) {
  sql.remove_key(database, id)
  |> result.map(fn(removed) { removed.rows != [] })
  |> result.map_error(storage.failure)
}

/// How many there were.
pub fn remove_every_key(
  database: pog.Connection,
) -> Result(Int, storage.Failure) {
  sql.remove_every_key(database)
  |> result.map(fn(removed) { removed.count })
  |> result.map_error(storage.failure)
}
