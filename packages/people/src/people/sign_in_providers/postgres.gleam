//// Keeps the providers of an administrator in PostgreSQL.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import people/sign_in_providers/sql
import pog
import storage

/// A provider with its client secret as the vault of the caller sealed it.
pub type Stored {
  Stored(
    name: String,
    /// What the button of the sign-in page says.
    label: String,
    issuer: String,
    client_id: String,
    sealed_secret: BitArray,
    scopes: String,
    params: String,
    required_claim: String,
    /// Otherwise a new person waits for an administrator.
    admits_everybody: Bool,
    enabled: Bool,
    revision: Int,
  )
}

pub fn all(database: pog.Connection) -> Result(List(Stored), storage.Failure) {
  use found <- result.map(
    sql.list_providers(database) |> result.map_error(storage.failure),
  )
  use row <- list.map(found.rows)
  Stored(
    name: row.name,
    label: row.label,
    issuer: row.issuer,
    client_id: row.client_id,
    sealed_secret: row.sealed_secret,
    scopes: row.scopes,
    params: row.params,
    required_claim: row.required_claim,
    admits_everybody: row.admits_everybody,
    enabled: row.enabled,
    revision: row.revision,
  )
}

/// Adds a provider without a revision and changes that revision of one. Gives
/// the new revision, or `None` when somebody else was first.
pub fn save(
  database: pog.Connection,
  stored: Stored,
  revision revision: Option(Int),
) -> Result(Option(Int), storage.Failure) {
  case revision {
    None ->
      sql.add_provider(
        database,
        stored.name,
        stored.label,
        stored.issuer,
        stored.client_id,
        stored.sealed_secret,
        stored.scopes,
        stored.params,
        stored.required_claim,
        stored.admits_everybody,
        stored.enabled,
      )
      |> result.map(fn(saved) { list.map(saved.rows, fn(row) { row.revision }) })
    Some(revision) ->
      sql.change_provider(
        database,
        stored.name,
        stored.issuer,
        revision,
        stored.label,
        stored.client_id,
        stored.sealed_secret,
        stored.scopes,
        stored.params,
        stored.required_claim,
        stored.admits_everybody,
        stored.enabled,
      )
      |> result.map(fn(saved) { list.map(saved.rows, fn(row) { row.revision }) })
  }
  |> result.map(fn(revisions) { list.first(revisions) |> option.from_result })
  |> result.map_error(storage.failure)
}

/// Whether there was such a provider.
pub fn remove(
  database: pog.Connection,
  name: String,
) -> Result(Bool, storage.Failure) {
  sql.remove_provider(database, name) |> any
}

/// The names of those that were on.
pub fn switch_all_off(
  database: pog.Connection,
) -> Result(List(String), storage.Failure) {
  sql.switch_all_off(database)
  |> result.map(fn(off) { list.map(off.rows, fn(row) { row.name }) })
  |> result.map_error(storage.failure)
}

/// Whether the secret was still the one of `before`.
pub fn replace_secret(
  database: pog.Connection,
  before: Stored,
  sealed_secret: BitArray,
) -> Result(Bool, storage.Failure) {
  sql.replace_secret(database, before.name, before.sealed_secret, sealed_secret)
  |> any
}

/// Whether the provider of this issuer is on, and stays so until the
/// transaction ends.
pub fn hold(
  transaction: pog.Connection,
  issuer: String,
) -> Result(Bool, storage.Failure) {
  sql.hold_provider(transaction, issuer) |> any
}

/// Ends the sessions and the grants of everybody of this issuer, and what the
/// provider said about them.
pub fn sign_out(
  transaction: pog.Connection,
  issuer: String,
) -> Result(Nil, storage.Failure) {
  use _ <- result.try(sql.lock_people(transaction, issuer) |> any)
  use _ <- result.try(sql.end_sessions_at(transaction, issuer) |> any)
  use _ <- result.try(sql.forget_grants_at(transaction, issuer) |> any)
  sql.withdraw_words_at(transaction, issuer) |> any |> result.replace(Nil)
}

fn any(
  returned: Result(pog.Returned(row), pog.QueryError),
) -> Result(Bool, storage.Failure) {
  returned
  |> result.map(fn(returned) { returned.count > 0 })
  |> result.map_error(storage.failure)
}
