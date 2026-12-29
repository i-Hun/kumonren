//// The runs of the curator with their reports.

import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/time/timestamp.{type Timestamp}
import pog
import skill_curation.{type Change, type Report}
import skill_hub/curator_run/sql
import storage

/// `kind` is "rebuild", "merge" or "archive"; `state` is "running", "done",
/// "proposed", "failed" or "undone".
pub type Run {
  Run(
    id: String,
    scope: String,
    kind: String,
    skills: List(String),
    state: String,
    report: Report,
    changes: List(Change),
    model: String,
    started_at: Timestamp,
  )
}

/// False when the id is taken, or another rebuild of the skill is open.
pub fn start(
  database: pog.Connection,
  id: String,
  scope: String,
  kind: String,
  skills: List(String),
  changes: List(Change),
  model: String,
) -> Result(Bool, storage.Failure) {
  sql.start_run(
    database,
    id,
    scope,
    kind,
    skills,
    json.to_string(skill_curation.report_json(skill_curation.empty_report)),
    json.to_string(skill_curation.changes_json(changes)),
    model,
  )
  |> result.map(fn(written) { written.count > 0 })
  |> result.map_error(storage.failure)
}

/// False when the run is not in the state `from`.
pub fn finish(
  database: pog.Connection,
  id: String,
  from: String,
  to: String,
  report: Report,
  changes: List(Change),
) -> Result(Bool, storage.Failure) {
  sql.finish_run(
    database,
    id,
    to,
    json.to_string(skill_curation.report_json(report)),
    json.to_string(skill_curation.changes_json(changes)),
    from,
  )
  |> result.map(fn(written) { written.count > 0 })
  |> result.map_error(storage.failure)
}

pub fn cancel_rebuild(
  transaction: pog.Connection,
  id: String,
) -> Result(Nil, storage.Failure) {
  sql.cancel_rebuild(transaction, id)
  |> result.map_error(storage.failure)
  |> result.replace(Nil)
}

pub fn find(
  database: pog.Connection,
  id: String,
) -> Result(List(Run), storage.Failure) {
  use found <- result.try(
    sql.find_run(database, id) |> result.map_error(storage.failure),
  )
  list.try_map(found.rows, fn(row) {
    run(
      row.id,
      row.scope,
      row.kind,
      row.skills,
      row.state,
      row.report,
      row.changes,
      row.model,
      row.started_at,
    )
  })
}

pub fn newest(
  database: pog.Connection,
  scopes: List(String),
  limit: Int,
) -> Result(List(Run), storage.Failure) {
  use found <- result.try(
    sql.list_runs(database, scopes, limit)
    |> result.map_error(storage.failure),
  )
  list.try_map(found.rows, fn(row) {
    run(
      row.id,
      row.scope,
      row.kind,
      row.skills,
      row.state,
      row.report,
      row.changes,
      row.model,
      row.started_at,
    )
  })
}

pub fn proposed(
  database: pog.Connection,
  scope: String,
) -> Result(List(Run), storage.Failure) {
  use found <- result.try(
    sql.list_proposed(database, scope) |> result.map_error(storage.failure),
  )
  list.try_map(found.rows, fn(row) {
    run(
      row.id,
      row.scope,
      row.kind,
      row.skills,
      row.state,
      row.report,
      row.changes,
      row.model,
      row.started_at,
    )
  })
}

pub fn merge_review(
  database: pog.Connection,
  scope: String,
  name: String,
  version: Int,
  stale_error: String,
) -> Result(Option(#(Bool, String)), storage.Failure) {
  use found <- result.try(
    sql.find_merge_review(database, scope, name, version, stale_error)
    |> result.map_error(storage.failure),
  )
  case found.rows {
    [] -> Ok(None)
    [row] -> Ok(Some(#(row.stale, row.changes)))
    [_, _, ..] ->
      Error(storage.Defect("multiple proposals for one merge version"))
  }
}

pub fn failed_rebuilds(
  database: pog.Connection,
  scope: String,
  name: String,
  version: Int,
) -> Result(Int, storage.Failure) {
  use found <- result.map(
    sql.count_failed(database, scope, name, int.to_string(version))
    |> result.map_error(storage.failure),
  )
  list.fold(found.rows, 0, fn(total, row) { total + row.failed })
}

fn run(
  id: String,
  scope: String,
  kind: String,
  skills: List(String),
  state: String,
  report: String,
  changes: String,
  model: String,
  started_at: Timestamp,
) -> Result(Run, storage.Failure) {
  let unreadable = fn(error) { storage.Defect(string.inspect(error)) }
  use report <- result.try(
    skill_curation.parse_report(report) |> result.map_error(unreadable),
  )
  use changes <- result.map(
    skill_curation.parse_changes(changes) |> result.map_error(unreadable),
  )
  Run(
    id:,
    scope:,
    kind:,
    skills:,
    state:,
    report:,
    changes:,
    model:,
    started_at:,
  )
}
