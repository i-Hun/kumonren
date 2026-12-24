//// What the PostgreSQL adapters of this module share.

import api_keys/domain
import api_keys/ports.{type StoreError}
import audit
import gleam/dict
import gleam/list
import gleam/option.{None}
import gleam/result
import pog
import storage

pub type Scope {
  Own(db: pog.Connection)
  Joined(tx: pog.Connection)
}

/// Runs a write in a transaction: its own, or the open one of the caller.
pub fn together(
  scope: Scope,
  work: fn(pog.Connection) -> Result(value, StoreError),
) -> Result(value, StoreError) {
  case scope {
    Own(db:) -> storage.transaction(db, on_failure: store_error, run: work)
    Joined(tx:) -> work(tx)
  }
}

pub fn connection(scope: Scope) -> pog.Connection {
  case scope {
    Own(db:) -> db
    Joined(tx:) -> tx
  }
}

/// The values of a row as a key.
pub fn key(
  id: String,
  owner: String,
  name: String,
  access: String,
  created_by: String,
  created_at: Int,
  expires_at: Int,
  live: Bool,
) -> Result(domain.Key, StoreError) {
  case domain.owner_from_text(owner), domain.access_from_text(access) {
    Ok(owner), Ok(access) ->
      Ok(domain.Key(
        id:,
        owner:,
        name:,
        access:,
        created_by:,
        created_at:,
        expires_at:,
        live:,
      ))
    _, _ -> Error(ports.StoreDefect("a key with an unknown owner or access"))
  }
}

/// An entry of the action log about a key, in the transaction of the change.
pub fn record(
  tx: pog.Connection,
  person: String,
  name: String,
  ids: List(String),
) -> Result(Nil, StoreError) {
  list.try_each(ids, fn(id) {
    audit.record_action(
      tx,
      audit.Action(
        actor: audit.Person(person),
        on_behalf_of: None,
        name:,
        target: "key/" <> id,
        outcome: audit.Allowed,
        facts: dict.new(),
      ),
    )
    |> result.map_error(store_error)
  })
}

pub fn query(
  returned: Result(pog.Returned(row), pog.QueryError),
) -> Result(List(row), StoreError) {
  case returned {
    Ok(returned) -> Ok(returned.rows)
    Error(error) -> Error(store_error(storage.failure(error)))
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
