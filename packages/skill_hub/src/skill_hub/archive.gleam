//// The archives read both by the curator and when resolving a skill label.

import gleam/list
import gleam/option.{type Option}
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

pub fn list(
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
