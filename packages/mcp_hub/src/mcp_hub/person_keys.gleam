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

pub type Operations {
  Operations(
    /// The servers of these scopes that want a key of this person. Problems of
    /// other servers go to the last argument.
    list: fn(ports.Catalog, ports.Keys, List(String), String, fn(String) -> Nil) ->
      Result(List(list_connections.Connection), storage.Failure),
    /// Begins the sign-in of a person at the provider of one of the servers of
    /// these scopes: server, person, and the address where the provider sends the
    /// browser back. What the cookie of the browser keeps, and where it goes on.
    begin: fn(ports.Catalog, List(String), String, String, String) ->
      Result(Option(#(String, String)), storage.Failure),
    /// The same for the next server after the sign-in to the hub: scopes, person,
    /// the servers that had their turn, and the address up to the name of a server.
    /// Problems of other servers go to the last argument.
    next: fn(
      ports.Catalog,
      ports.Keys,
      List(String),
      String,
      List(String),
      String,
      fn(String) -> Nil,
    ) -> Result(Option(Next), storage.Failure),
    /// Ends it: scopes, server, person and address as before, whether the person
    /// chose this server, then what the browser brought back, which is the cookie,
    /// `state` and `code`. A word for the screen:
    /// `connected`, `attempt_refused`, `provider_refused` or `provider_silent`.
    finish: fn(
      ports.Catalog,
      ports.Keys,
      List(String),
      String,
      String,
      String,
      ports.Asked,
      #(String, String, String),
    ) -> Result(String, storage.Failure),
    /// Whether this person, the last argument, had a key for this server.
    disconnect: fn(pog.Connection, String, String) ->
      Result(Bool, storage.Failure),
    /// All keys of a person, in the transaction that shuts them out.
    forget: fn(pog.Connection, String) -> Result(Nil, storage.Failure),
    /// The keys of everybody, and how many there were.
    forget_all: fn(pog.Connection) -> Result(Int, storage.Failure),
  )
}

pub const operations =
  Operations(list:, begin:, next:, finish:, disconnect:, forget:, forget_all:)

fn list(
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

fn begin(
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

fn next(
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

fn finish(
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

fn disconnect(
  database: pog.Connection,
  server: String,
  person: String,
) -> Result(Bool, storage.Failure) {
  postgres.disconnect(database, server, person) |> result.map_error(failure)
}

fn forget(
  transaction: pog.Connection,
  person: String,
) -> Result(Nil, storage.Failure) {
  postgres.forget_person(transaction, person) |> result.map_error(failure)
}

fn forget_all(database: pog.Connection) -> Result(Int, storage.Failure) {
  postgres.forget_persons(database) |> result.map_error(failure)
}

fn failure(error: ports.StoreError) -> storage.Failure {
  case error {
    ports.StoreUnavailable -> storage.Unavailable
    ports.StoreDefect(detail:) -> storage.Defect(detail)
  }
}
