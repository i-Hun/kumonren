//// A merge may change only skills with the same recipients and no named agent
//// references. Agent bodies are only used here to decide that policy.

import gleam/bool
import gleam/list
import gleam/option
import gleam/result
import gleam/set.{type Set}
import pog
import registry
import skill_hub/bundle
import skill_hub/check
import skill_hub/merge_policy/sql
import storage

/// Called in a transaction or in a read-only snapshot.
pub fn eligible(
  database: pog.Connection,
  scope: String,
  names: List(String),
) -> Result(Bool, storage.Failure) {
  use recipients <- result.try(
    sql.different_recipients(database, scope, names)
    |> result.map_error(storage.failure),
  )
  use <- bool.guard(recipients.rows != [], Ok(False))
  use checked <- result.try(
    sql.checked_agent_digests(database) |> result.map_error(storage.failure),
  )
  use <- bool.guard(checked.rows == [], Ok(True))
  use bodies <- result.try(registry.published_skill_bodies(
    database,
    list.map(checked.rows, fn(row) { row.sha256 }),
  ))
  let references = list.map(names, fn(name) { scope <> "/" <> name })
  unnamed(bodies, set.from_list(references))
}

/// Hold the actual writers out until the caller commits its merge decision.
pub fn lock(transaction: pog.Connection) -> Result(Nil, storage.Failure) {
  use Nil <- result.try(registry.lock_version_writes(transaction))
  sql.lock_access_and_cards(transaction)
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}

pub fn lock_archives(
  transaction: pog.Connection,
) -> Result(Nil, storage.Failure) {
  sql.lock_archives(transaction)
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}

fn unnamed(
  bodies: List(String),
  references: Set(String),
) -> Result(Bool, storage.Failure) {
  case bodies {
    [] -> Ok(True)
    [body, ..rest] -> {
      let invalid = storage.Defect("invalid checked agent bundle")
      use files <- result.try(
        bundle.decode(body) |> result.replace_error(invalid),
      )
      use agent <- result.try(
        check.agent_of(files) |> option.to_result(invalid),
      )
      use <- bool.guard(
        list.any(agent.skills, set.contains(references, _)),
        Ok(False),
      )
      unnamed(rest, references)
    }
  }
}
