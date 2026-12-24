//// What the hub does with the keys that belong to persons.

import gleam/result
import mcp_hub/key_store/postgres
import mcp_hub/list_connections/handler as list_connections
import mcp_hub/ports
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
    /// Whether this person, the last argument, had a key for this server.
    disconnect: fn(pog.Connection, String, String) ->
      Result(Bool, storage.Failure),
    /// All keys of a person, in the transaction that shuts them out.
    forget: fn(pog.Connection, String) -> Result(Nil, storage.Failure),
    /// The keys of everybody, and how many there were.
    forget_all: fn(pog.Connection) -> Result(Int, storage.Failure),
  )
}

pub const operations = Operations(list:, disconnect:, forget:, forget_all:)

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
