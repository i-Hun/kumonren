//// Containment belongs to the registry record, not a label or a version.
//// The hub owns the transaction that also stores the Stop requests.

import gleam/dict
import gleam/list
import gleam/result
import gleam/time/timestamp.{type Timestamp}
import pog
import registry
import skill_hub/postgres
import skill_hub/quarantine/sql
import skill_hub/retirement/sql as retirement
import storage

pub type Decision {
  Decision(
    revision: Int,
    quarantined: Bool,
    actor: String,
    reason: String,
    turns: List(String),
    cancelled: Int,
  )
}

/// A record can still have running turns after its production label moves.
pub fn known(
  database: pog.Connection,
  scope: String,
  name: String,
) -> Result(Bool, registry.Refusal) {
  use history <- result.try(registry.read_history(
    registry.in_transaction(database),
    scopes: [scope],
    record: registry.Record(scope, registry.Skill, name),
  ))
  let published =
    list.filter_map(history.versions, fn(version) {
      case version.state == registry.Published {
        True -> Ok(version.sha256)
        False -> Error(Nil)
      }
    })
  use cards <- result.map(postgres.find_cards(database, published))
  list.any(dict.values(cards), fn(card) { card.agent && card.name == name })
}

pub fn blocked(
  database: pog.Connection,
  scope: String,
  name: String,
) -> Result(Bool, storage.Failure) {
  use found <- result.map(
    sql.blocked(database, scope, name) |> result.map_error(storage.failure),
  )
  case found.rows {
    [] -> False
    [row, ..] -> row.quarantined
  }
}

/// Hold a shared lock through opening. Never block behind an operator who
/// needs this same session lock. A retry reads a new snapshot.
pub fn admit(
  transaction: pog.Connection,
  session: String,
) -> Result(Bool, storage.Failure) {
  use found <- result.try(
    sql.admission(transaction, session) |> result.map_error(storage.failure),
  )
  case found.rows {
    [] -> Ok(True)
    [row, ..] if !row.acquired -> Error(storage.Unavailable)
    [row, ..] -> {
      use stopped <- result.map(blocked(transaction, row.scope, row.name))
      !stopped
    }
  }
}

pub fn lock(
  transaction: pog.Connection,
  scope: String,
  name: String,
) -> Result(Nil, storage.Failure) {
  sql.lock_agent(transaction, scope, name)
  |> result.map_error(storage.failure)
  |> result.replace(Nil)
}

/// Hold the same fence against quarantine and share changes without waiting.
pub fn try_hold(
  transaction: pog.Connection,
  scope: String,
  name: String,
) -> Result(Bool, storage.Failure) {
  use found <- result.map(
    sql.try_hold_agent(transaction, scope, name)
    |> result.map_error(storage.failure),
  )
  case found.rows {
    [row] -> row.acquired
    _ -> False
  }
}

pub fn conversations(
  transaction: pog.Connection,
  scope: String,
  name: String,
) -> Result(List(String), storage.Failure) {
  use found <- result.map(
    sql.conversations(transaction, scope, name)
    |> result.map_error(storage.failure),
  )
  list.map(found.rows, fn(row) { row.conversation })
}

pub fn latest(
  database: pog.Connection,
  scope: String,
  name: String,
) -> Result(Decision, storage.Failure) {
  use found <- result.map(
    sql.latest(database, scope, name) |> result.map_error(storage.failure),
  )
  case found.rows {
    [] -> Decision(0, False, "", "", [], 0)
    [row, ..] ->
      Decision(
        row.revision,
        row.quarantined,
        row.actor,
        row.reason,
        row.turns,
        row.cancelled,
      )
  }
}

/// Scope and name of each agent that is quarantined now.
pub fn all_quarantined(
  database: pog.Connection,
) -> Result(List(#(String, String)), storage.Failure) {
  use found <- result.map(
    sql.all_quarantined(database) |> result.map_error(storage.failure),
  )
  list.map(found.rows, fn(row) { #(row.scope, row.name) })
}

pub fn record(
  transaction: pog.Connection,
  scope: String,
  name: String,
  decision: Decision,
) -> Result(Nil, storage.Failure) {
  sql.decide(
    transaction,
    scope,
    name,
    decision.revision,
    decision.quarantined,
    decision.actor,
    decision.reason,
    decision.turns,
    decision.cancelled,
  )
  |> result.map_error(storage.failure)
  |> result.replace(Nil)
}

/// One decision that retired the record or brought it back. A
/// retired agent takes no new turn; a turn that has a version finishes it.
pub type Retirement {
  Retirement(revision: Int, retired: Bool, actor: String, changed_at: Timestamp)
}

/// Every decision, the newest first.
pub fn retirements(
  database: pog.Connection,
  scope: String,
  name: String,
) -> Result(List(Retirement), storage.Failure) {
  use found <- result.map(
    retirement.list_retirements(database, scope, name)
    |> result.map_error(storage.failure),
  )
  use row <- list.map(found.rows)
  Retirement(row.revision, row.retired, row.actor, row.changed_at)
}

pub fn retired(
  database: pog.Connection,
  scope: String,
  name: String,
) -> Result(Bool, storage.Failure) {
  use decisions <- result.map(retirements(database, scope, name))
  case decisions {
    [] -> False
    [latest, ..] -> latest.retired
  }
}

/// Currently retired records, with the revision that keeps them retired.
pub fn current_retirements(
  database: pog.Connection,
) -> Result(List(#(String, String, Int)), storage.Failure) {
  use found <- result.map(
    retirement.current_retirements(database)
    |> result.map_error(storage.failure),
  )
  list.map(found.rows, fn(row) { #(row.scope, row.name, row.revision) })
}

/// The caller holds `lock` and read the decision before this one.
pub fn record_retirement(
  transaction: pog.Connection,
  scope: String,
  name: String,
  revision: Int,
  retired retired: Bool,
  actor actor: String,
) -> Result(Nil, storage.Failure) {
  retirement.decide_retirement(
    transaction,
    scope,
    name,
    revision,
    retired,
    actor,
  )
  |> result.map_error(storage.failure)
  |> result.replace(Nil)
}
