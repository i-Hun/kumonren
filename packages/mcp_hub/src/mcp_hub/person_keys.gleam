//// What the hub does with the keys that belong to persons.

import gleam/option.{type Option}
import gleam/result
import mcp_hub/begin_sign_in/handler as begin_sign_in
import mcp_hub/finish_sign_in/handler as finish_sign_in
import mcp_hub/key_store/postgres
import mcp_hub/list_connections/handler as list_connections
import mcp_hub/ports
import mcp_hub/sign_in
import pog
import storage

pub type Operations {
  Operations(
    /// The servers of these scopes that want a key of this person. Problems of
    /// other servers go to the last argument.
    list: fn(
      ports.Catalog,
      ports.Keys,
      List(String),
      String,
      fn(String) -> Nil,
    ) ->
      Result(List(list_connections.Connection), storage.Failure),
    /// Begins the sign-in of a person at the provider of one of the servers of
    /// these scopes: server, person, and the address where the provider sends the
    /// browser back. What the cookie of the browser keeps, and where it goes on.
    begin: fn(ports.Catalog, List(String), String, String, String) ->
      Result(Option(#(String, String)), storage.Failure),
    /// Ends it: scopes, person and address as before, then what the browser brought
    /// back, which is the cookie, `state` and `code`. A word for the screen:
    /// `connected`, `attempt_refused`, `provider_refused` or `provider_silent`.
    finish: fn(
      ports.Catalog,
      ports.Keys,
      List(String),
      String,
      String,
      #(String, String, String),
    ) ->
      Result(String, storage.Failure),
    /// Whether this person, the last argument, had a key for this server.
    disconnect: fn(pog.Connection, String, String) ->
      Result(Bool, storage.Failure),
    /// All keys of a person, in the transaction that shuts them out.
    forget: fn(pog.Connection, String) -> Result(Nil, storage.Failure),
    /// The keys of everybody, and how many there were.
    forget_all: fn(pog.Connection) -> Result(Int, storage.Failure),
  )
}

pub const operations = Operations(
  list:,
  begin:,
  finish:,
  disconnect:,
  forget:,
  forget_all:,
)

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

fn finish(
  store: ports.Catalog,
  keys: ports.Keys,
  scopes: List(String),
  person: String,
  redirect_uri: String,
  returned: #(String, String, String),
) -> Result(String, storage.Failure) {
  let #(cookie, state, code) = returned
  let ended = {
    use attempt <- result.try(
      sign_in.from_text(cookie)
      |> result.replace_error(finish_sign_in.NotYours),
    )
    finish_sign_in.Command(
      scopes:,
      person:,
      redirect_uri:,
      attempt:,
      state:,
      code:,
    )
    |> finish_sign_in.handle(store, keys, _)
  }
  case ended {
    Ok(Nil) -> Ok("connected")
    Error(finish_sign_in.NotYours) -> Ok("attempt_refused")
    Error(finish_sign_in.Provider(ports.GrantOver)) -> Ok("provider_refused")
    Error(finish_sign_in.Provider(ports.ProviderSilent)) ->
      Ok("provider_silent")
    Error(finish_sign_in.Provider(ports.ProviderBroken(detail:))) ->
      Error(storage.Defect("the provider of a server: " <> detail))
    Error(finish_sign_in.NotSealed) -> Error(storage.Defect("not encrypted"))
    Error(finish_sign_in.Store(error)) -> Error(failure(error))
  }
}

fn disconnect(
  db: pog.Connection,
  server: String,
  person: String,
) -> Result(Bool, storage.Failure) {
  postgres.disconnect(db, server, person) |> result.map_error(failure)
}

fn forget(tx: pog.Connection, person: String) -> Result(Nil, storage.Failure) {
  postgres.forget_person(tx, person) |> result.map_error(failure)
}

fn forget_all(db: pog.Connection) -> Result(Int, storage.Failure) {
  postgres.forget_persons(db) |> result.map_error(failure)
}

fn failure(error: ports.StoreError) -> storage.Failure {
  case error {
    ports.StoreUnavailable -> storage.Unavailable
    ports.StoreDefect(detail:) -> storage.Defect(detail)
  }
}
