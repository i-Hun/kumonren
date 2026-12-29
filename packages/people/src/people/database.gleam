//// What the PostgreSQL adapters of this module share.

import audit
import gleam/dict
import gleam/int
import gleam/option.{None}
import gleam/result
import people/ports.{type StoreError}
import pog
import storage

pub type Scope {
  Own(database: pog.Connection)
  Joined(transaction: pog.Connection)
}

/// Runs a write in a transaction: its own, or the open one of the caller.
pub fn together(
  scope: Scope,
  work: fn(pog.Connection) -> Result(value, StoreError),
) -> Result(value, StoreError) {
  case scope {
    Own(database:) ->
      storage.transaction(database, on_failure: store_error, run: work)
    Joined(transaction:) -> work(transaction)
  }
}

/// An entry of the action log about a person, in the transaction of the change.
pub fn record(
  transaction: pog.Connection,
  actor: audit.Actor,
  name: String,
  person_id: String,
  outcome: audit.Outcome,
) -> Result(Nil, StoreError) {
  audit.record_action(
    transaction,
    audit.Action(
      actor:,
      on_behalf_of: None,
      name:,
      target: "person/" <> person_id,
      outcome:,
      facts: dict.new(),
    ),
  )
  |> result.map_error(store_error)
}

pub fn seconds(count: Int) -> Float {
  int.to_float(count)
}

pub fn query(
  returned: Result(pog.Returned(row), pog.QueryError),
) -> Result(pog.Returned(row), StoreError) {
  result.map_error(returned, fn(error) { store_error(storage.failure(error)) })
}

pub fn done(
  returned: Result(pog.Returned(row), pog.QueryError),
) -> Result(Nil, StoreError) {
  query(returned) |> result.replace(Nil)
}

pub fn found(
  returned: Result(pog.Returned(row), pog.QueryError),
) -> Result(Bool, StoreError) {
  query(returned) |> result.map(fn(returned) { returned.count > 0 })
}

/// `yes` when the statement changed a row.
pub fn changed(
  returned: Result(pog.Returned(row), pog.QueryError),
  yes yes: outcome,
  no no: outcome,
) -> Result(outcome, StoreError) {
  use returned <- result.map(query(returned))
  case returned.count > 0 {
    True -> yes
    False -> no
  }
}

pub fn store_error(failure: storage.Failure) -> StoreError {
  case failure {
    storage.Unavailable -> ports.StoreUnavailable
    storage.Constraint(name:) ->
      ports.StoreDefect(detail: "constraint " <> name)
    storage.Defect(detail:) -> ports.StoreDefect(detail:)
  }
}
