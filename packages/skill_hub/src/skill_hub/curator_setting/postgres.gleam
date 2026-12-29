//// What each owner has set for the curator.

import gleam/dict.{type Dict}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import skill_curation.{type Overrides, type Settings, Overrides}
import skill_hub/curator_setting/sql
import storage

const no_number = -1

const no_text = "-"

pub fn read(
  database: pog.Connection,
  owner: String,
) -> Result(Overrides, storage.Failure) {
  read_versioned(database, owner) |> result.map(fn(found) { found.0 })
}

fn read_versioned(
  database: pog.Connection,
  owner: String,
) -> Result(#(Overrides, String), storage.Failure) {
  use found <- result.map(
    sql.read_setting(database, owner) |> result.map_error(storage.failure),
  )
  case found.rows {
    [] -> #(skill_curation.unset, "")
    [row, ..] -> {
      let number = fn(value) {
        case value == no_number {
          True -> None
          False -> Some(value)
        }
      }
      let switch = fn(value) { option.map(number(value), fn(on) { on == 1 }) }
      #(
        Overrides(
          curation: switch(row.curation),
          merging: switch(row.merging),
          rebuild: switch(row.rebuild),
          limit_bytes: number(row.limit_bytes),
          target_bytes: number(row.target_bytes),
          every_hours: number(row.every_hours),
          stale_days: number(row.stale_days),
          archive_days: number(row.archive_days),
          model: case row.model == no_text {
            True -> None
            False -> Some(row.model)
          },
        ),
        row.revision,
      )
    }
  }
}

pub fn rebuild_policy(
  database: pog.Connection,
  scope: String,
) -> Result(#(Settings, String), storage.Failure) {
  use #(installation, installed) <- result.try(read_versioned(
    database,
    "installation",
  ))
  use #(own, owned) <- result.map(read_versioned(
    database,
    skill_curation.owner_of(scope),
  ))
  #(skill_curation.effective(installation, own), installed <> "/" <> owned)
}

pub fn locked_rebuild_policy(
  transaction: pog.Connection,
  scope: String,
) -> Result(#(Settings, String), storage.Failure) {
  use _ <- result.try(
    sql.lock_rebuild_settings(transaction, skill_curation.owner_of(scope))
    |> result.map_error(storage.failure),
  )
  rebuild_policy(transaction, scope)
}

pub fn intervals(
  database: pog.Connection,
  owners: List(String),
) -> Result(Dict(String, Int), storage.Failure) {
  use found <- result.map(
    sql.read_intervals(database, owners) |> result.map_error(storage.failure),
  )
  list.fold(found.rows, dict.new(), fn(intervals, row) {
    case row.every_hours {
      Some(hours) -> dict.insert(intervals, row.owner, hours)
      None -> intervals
    }
  })
}

pub fn save(
  database: pog.Connection,
  owner: String,
  wanted: Overrides,
  by: String,
) -> Result(Nil, storage.Failure) {
  let number = fn(value: Option(Int)) { option.unwrap(value, no_number) }
  let switch = fn(value: Option(Bool)) {
    case value {
      Some(True) -> 1
      Some(False) -> 0
      None -> no_number
    }
  }
  use tx <- storage.transaction(database, fn(failure) { failure })
  use _ <- result.try(
    sql.lock_setting(tx, owner) |> result.map_error(storage.failure),
  )
  sql.save_setting(
    tx,
    owner,
    switch(wanted.curation),
    switch(wanted.merging),
    switch(wanted.rebuild),
    number(wanted.limit_bytes),
    number(wanted.target_bytes),
    number(wanted.every_hours),
    number(wanted.stale_days),
    number(wanted.archive_days),
    option.unwrap(wanted.model, no_text),
    by,
  )
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}
