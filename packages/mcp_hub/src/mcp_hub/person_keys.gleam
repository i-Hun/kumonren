//// What the hub does with the keys that belong to persons.

import gleam/option.{type Option}
import gleam/result
import mcp_hub/begin_sign_in/handler as begin_sign_in
import mcp_hub/connect_next/handler as connect_next
import mcp_hub/finish_sign_in/handler as finish_sign_in
import mcp_hub/key_store/postgres
import mcp_hub/list_connections/handler as list_connections
import mcp_hub/ports
import mcp_hub/sign_in
import pog
import storage

/// A server that a person passes right after their sign-in. `attempt` is for the
/// cookie of the browser.
pub type Next {
  Next(server: String, attempt: String, address: String, tried: List(String))
}

/// The servers of these scopes that want a key of this person. Problems of
/// other servers go to the last argument.
pub fn list(
  store: ports.Catalog,
  keys: ports.Keys,
  scopes: List(String),
  person: String,
  report: fn(String) -> Nil,
) -> Result(List(list_connections.Connection), storage.Failure) {
  let command = list_connections.Command(scopes:, person:)
  list_connections.handle(store, keys, command, report)
  |> result.map_error(failure)
}

/// Begin signing in to connect a person's key. Returns the cookie value and
/// where the browser goes next.
pub fn begin(
  store: ports.Catalog,
  scopes: List(String),
  server: String,
  person: String,
  redirect_uri: String,
) -> Result(Option(#(String, String)), storage.Failure) {
  begin_sign_in.Command(scopes:, server:, person:, redirect_uri:)
  |> begin_sign_in.handle(store, _)
  |> result.map(
    option.map(_, fn(begun) { #(sign_in.to_text(begun.0), begun.1) }),
  )
  |> result.map_error(failure)
}

/// The next server after signing in to the hub, skipping servers already tried.
/// Problems of other servers go to the last argument.
pub fn next(
  store: ports.Catalog,
  keys: ports.Keys,
  scopes: List(String),
  person: String,
  tried: List(String),
  callback: String,
  report: fn(String) -> Nil,
) -> Result(Option(Next), storage.Failure) {
  connect_next.Command(scopes:, person:, tried:, callback:)
  |> connect_next.handle(store, keys, _, report)
  |> result.map(
    option.map(_, fn(next) {
      let connect_next.Next(server:, attempt:, address:, tried:) = next
      Next(server:, attempt: sign_in.to_text(attempt), address:, tried:)
    }),
  )
  |> result.map_error(failure)
}

/// Finish the sign-in using the cookie, state and code returned by the browser.
/// The outcome is `connected`, `attempt_refused`, `provider_refused` or
/// `provider_silent`.
pub fn finish(
  store: ports.Catalog,
  keys: ports.Keys,
  scopes: List(String),
  server: String,
  person: String,
  redirect_uri: String,
  asked: ports.Asked,
  returned: #(String, String, String),
) -> Result(String, storage.Failure) {
  let #(cookie, state, code) = returned
  let command =
    finish_sign_in.Command(
      scopes:,
      server:,
      person:,
      redirect_uri:,
      asked:,
      attempt: sign_in.from_text(cookie),
      state:,
      code:,
    )
  case finish_sign_in.handle(store, keys, command) {
    Ok(Nil) -> Ok("connected")
    Error(finish_sign_in.NotYours) -> Ok("attempt_refused")
    Error(finish_sign_in.Provider(ports.GrantOver)) -> Ok("provider_refused")
    Error(finish_sign_in.Provider(ports.ProviderSilent)) ->
      Ok("provider_silent")
    Error(finish_sign_in.Provider(ports.ProviderBroken(detail:))) ->
      Error(storage.Defect("the provider of " <> server <> ": " <> detail))
    Error(finish_sign_in.NotSealed) -> Error(storage.Defect("not encrypted"))
    Error(finish_sign_in.Store(error)) -> Error(failure(error))
  }
}

/// Whether the person had a key for this server.
pub fn disconnect(
  database: pog.Connection,
  server: String,
  person: String,
) -> Result(Bool, storage.Failure) {
  postgres.disconnect(database, server, person) |> result.map_error(failure)
}

pub fn forget(
  transaction: pog.Connection,
  person: String,
) -> Result(Nil, storage.Failure) {
  postgres.forget_person(transaction, person) |> result.map_error(failure)
}

pub fn forget_all(database: pog.Connection) -> Result(Int, storage.Failure) {
  postgres.forget_persons(database) |> result.map_error(failure)
}

fn failure(error: ports.StoreError) -> storage.Failure {
  case error {
    ports.StoreUnavailable -> storage.Unavailable
    ports.StoreDefect(detail:) -> storage.Defect(detail)
  }
}
