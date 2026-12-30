//// What is archived, used and excluded from the curator.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/time/timestamp.{type Timestamp}
import pog
import skill_hub/skill_state/sql
import storage

/// `run` is the run of the curator that archived it, `None` for a person.
pub type Archived {
  Archived(
    scope: String,
    name: String,
    run: Option(String),
    by: String,
    at: Timestamp,
  )
}

pub type Use {
  Use(scope: String, name: String, last_used_at: Timestamp, uses: Int)
}

/// Whether the state changed.
pub fn archive(
  database: pog.Connection,
  scope: String,
  name: String,
  archived: Bool,
  run: Option(String),
  by: String,
) -> Result(Bool, storage.Failure) {
  use tx <- storage.transaction(database, fn(failure) { failure })
  use Nil <- result.try(lock_archive(tx, scope, name))
  write_archive(tx, scope, name, archived, run, by)
}

pub fn archive_state(
  database: pog.Connection,
  scope: String,
  name: String,
) -> Result(#(Int, Bool), storage.Failure) {
  use found <- result.map(
    sql.read_archive_state(database, scope, name)
    |> result.map_error(storage.failure),
  )
  case found.rows {
    [row, ..] -> #(row.change, row.archived)
    [] -> #(0, False)
  }
}

pub fn archive_if_revision(
  database: pog.Connection,
  scope: String,
  name: String,
  archived: Bool,
  revision: Int,
  run: Option(String),
  by: String,
) -> Result(Option(Bool), storage.Failure) {
  use tx <- storage.transaction(database, fn(failure) { failure })
  use Nil <- result.try(lock_archive(tx, scope, name))
  use #(current, _) <- result.try(archive_state(tx, scope, name))
  case current == revision {
    False -> Ok(None)
    True ->
      write_archive(tx, scope, name, archived, run, by) |> result.map(Some)
  }
}

pub fn try_hold_archive(
  tx: pog.Connection,
  scope: String,
  name: String,
) -> Result(Bool, storage.Failure) {
  use found <- result.map(
    sql.try_hold_archive(tx, scope, name) |> result.map_error(storage.failure),
  )
  case found.rows {
    [row] -> row.acquired
    _ -> False
  }
}

fn lock_archive(
  tx: pog.Connection,
  scope: String,
  name: String,
) -> Result(Nil, storage.Failure) {
  // A separate statement gives subsequent reads a fresh snapshot after waiting.
  sql.lock_archive(tx, scope, name)
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}

fn write_archive(
  database: pog.Connection,
  scope: String,
  name: String,
  archived: Bool,
  run: Option(String),
  by: String,
) -> Result(Bool, storage.Failure) {
  sql.add_archive_change(
    database,
    scope,
    name,
    archived,
    option.unwrap(run, ""),
    by,
  )
  |> result.map(fn(written) { written.count > 0 })
  |> result.map_error(storage.failure)
}

pub fn archived(
  database: pog.Connection,
  scopes: List(String),
) -> Result(List(Archived), storage.Failure) {
  use found <- result.map(
    sql.list_archived(database, scopes) |> result.map_error(storage.failure),
  )
  use row <- list.map(found.rows)
  Archived(
    scope: row.scope,
    name: row.name,
    run: row.run_id,
    by: row.changed_by,
    at: row.changed_at,
  )
}

pub fn used(
  database: pog.Connection,
  scope: String,
  name: String,
) -> Result(Nil, storage.Failure) {
  sql.record_use(database, scope, name)
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}

pub fn uses(
  database: pog.Connection,
  scopes: List(String),
) -> Result(List(Use), storage.Failure) {
  use found <- result.map(
    sql.list_uses(database, scopes) |> result.map_error(storage.failure),
  )
  use row <- list.map(found.rows)
  Use(row.scope, row.name, row.last_used_at, row.uses)
}

pub fn exclude(
  database: pog.Connection,
  scope: String,
  name: String,
  excluded: Bool,
  by: String,
) -> Result(Nil, storage.Failure) {
  case excluded {
    True -> sql.add_exclusion(database, scope, name, by)
    False -> sql.delete_exclusion(database, scope, name)
  }
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}

pub fn excluded(
  database: pog.Connection,
  scopes: List(String),
) -> Result(List(#(String, String)), storage.Failure) {
  use found <- result.map(
    sql.list_exclusions(database, scopes) |> result.map_error(storage.failure),
  )
  list.map(found.rows, fn(row) { #(row.scope, row.name) })
}
