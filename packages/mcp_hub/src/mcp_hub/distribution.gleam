//// Personal server versions proposed by an agent distribution. They never go
//// into use until the normal catalog switch is turned on.

import gleam/bool
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import mcp_hub/catalog
import mcp_hub/catalog_store/postgres
import mcp_hub/catalog_store/sql
import mcp_hub/domain
import mcp_hub/ports
import mcp_hub/server_text
import pog
import registry
import storage

pub type Server {
  Server(
    name: String,
    description: String,
    url: String,
    tools: List(#(String, String)),
  )
}

type Review {
  First
  Existing(history: registry.History, id: Int, move: Int)
}

pub type Refusal {
  InvalidServer
  InvalidEndpoint
  ReservedName
  Conflict
  EndpointHasKeys
  NoSuchServer
  ReviewRequired
  ReviewedDefinitionChanged
  Unavailable
}

pub type Operations {
  Operations(
    server: fn(String, String, String, List(#(String, String))) -> Server,
    definition_digest: fn(Server) -> String,
    enable: fn(pog.Connection, String, String, String, String) ->
      Result(Nil, Refusal),
    check: fn(pog.Connection, String, Server, Option(String)) ->
      Result(Nil, Refusal),
    stage: fn(pog.Connection, String, Server, Option(String)) ->
      Result(String, Refusal),
    message: fn(Refusal) -> String,
    erase_person: fn(pog.Connection, String) -> Result(Nil, storage.Failure),
  )
}

pub const operations =
  Operations(
    server: Server,
    definition_digest:,
    enable:,
    check:,
    stage:,
    message:,
    erase_person:,
  )

fn definition_digest(server: Server) -> String {
  domain.digest(definition_text(server))
}

fn enable(
  database: pog.Connection,
  scope: String,
  name: String,
  person: String,
  sha256: String,
) -> Result(Nil, Refusal) {
  let entry = catalog.Entry(name:, scope:, audience: catalog.Everybody)
  case postgres.switch(database, entry, catalog.On, person, Some(sha256)) {
    Ok(ports.Switched) -> Ok(Nil)
    Ok(ports.NoServer) -> Error(NoSuchServer)
    Ok(ports.ReviewRequired) -> Error(ReviewRequired)
    Ok(ports.ReviewedDefinitionChanged) -> Error(ReviewedDefinitionChanged)
    Error(_) -> Error(Unavailable)
  }
}

pub const review_hint = "Pass the reviewed definition digest with --reviewed."

fn message(refusal: Refusal) -> String {
  case refusal {
    InvalidServer -> "An MCP server or tool definition is invalid."
    InvalidEndpoint ->
      "An MCP endpoint must be a plain HTTPS URL without credentials, query or fragment."
    ReservedName -> "That MCP server name is reserved."
    Conflict -> "That MCP server name or version conflicts with the catalog."
    EndpointHasKeys ->
      "An MCP endpoint with stored credentials cannot be changed by a distribution."
    NoSuchServer -> "This scope has no such MCP server."
    ReviewRequired -> review_hint
    ReviewedDefinitionChanged ->
      "The current MCP definition does not match the reviewed SHA-256. Review it again before enabling."
    Unavailable -> "The MCP catalog could not be checked or changed."
  }
}

fn check(
  database: pog.Connection,
  person: String,
  server: Server,
  previous: Option(String),
) -> Result(Nil, Refusal) {
  use _ <- result.try(checked_text(server))
  use found <- result.try(query(sql.server_scope(database, server.name)))
  let scope =
    list.first(found.rows)
    |> option.from_result
    |> option.map(fn(row) { row.scope })
  let versions = registry.postgres(database)
  review(
    database,
    entry(person, server),
    scope,
    server.url,
    previous,
    fn(scopes, record) { registry.read_history(versions, scopes, record) },
  )
  |> result.replace(Nil)
}

fn stage(
  database: pog.Connection,
  person: String,
  server: Server,
  previous: Option(String),
) -> Result(String, Refusal) {
  use body <- result.try(checked_text(server))
  use transaction <- storage.transaction(database, on_failure: fn(_) {
    Unavailable
  })
  use _ <- result.try(query(sql.lock_catalog_writes(transaction)))
  // A credential save holds the same server row until it commits. Check for
  // stored credentials only after taking the lock.
  use found <- result.try(query(sql.lock_server(transaction, server.name)))
  let scope =
    list.first(found.rows)
    |> option.from_result
    |> option.map(fn(row) { row.scope })
  let entry = entry(person, server)
  use plan <- result.try(
    review(transaction, entry, scope, server.url, previous, fn(scopes, record) {
      registry.locked_history(transaction, scopes, record)
    }),
  )
  let #(history, id, move) = case plan {
    First -> #(registry.History(versions: [], moves: []), None, 0)
    Existing(history:, id:, move:) -> #(history, Some(id), move)
  }
  use version <- result.try(
    postgres.stage_off(transaction, entry, body, person, history, move)
    |> result.replace_error(Unavailable),
  )
  use id <- result.map(case id {
    None -> resource_id(transaction, postgres.record(entry))
    Some(id) -> Ok(id)
  })
  stamp(id, version, move + 1)
}

fn review(
  database: pog.Connection,
  entry: catalog.Entry,
  scope: Option(String),
  url: String,
  previous: Option(String),
  history_of: fn(List(String), registry.Record) ->
    Result(registry.History, registry.Refusal),
) -> Result(Review, Refusal) {
  let record = postgres.record(entry)
  let scopes = [entry.scope]
  case scope, previous {
    None, None ->
      case history_of(scopes, record) {
        Ok(_) -> Error(Conflict)
        Error(refusal) ->
          case refusal == registry.NotFound {
            True -> Ok(First)
            False -> Error(registry_refusal(refusal))
          }
      }
    Some(scope), Some(previous) if scope == entry.scope -> {
      use history <- result.try(
        history_of(scopes, record) |> result.map_error(registry_refusal),
      )
      let #(move, current) = postgres.current_version(history)
      use version <- result.try(option.to_result(current, Conflict))
      use id <- result.try(resource_id(database, record))
      use <- bool.guard(
        stamp(id, version, move) != previous || pending(history),
        Error(Conflict),
      )
      use current <- result.try(
        registry.read_version(
          registry.postgres(database),
          scopes,
          record,
          registry.Numbered(version),
        )
        |> result.map_error(registry_refusal),
      )
      use _ <- result.map(keep_credentials(database, entry.name, current.1, url))
      Existing(history:, id:, move:)
    }
    _, _ -> Error(Conflict)
  }
}

fn pending(history: registry.History) -> Bool {
  list.any(history.versions, fn(version) {
    version.state == registry.Draft || version.state == registry.InReview
  })
}

fn resource_id(
  database: pog.Connection,
  record: registry.Record,
) -> Result(Int, Refusal) {
  registry.resource_id(database, [record.scope], record)
  |> result.map_error(registry_refusal)
}

fn stamp(id: Int, version: Int, move: Int) -> String {
  int.to_string(id)
  <> ":"
  <> int.to_string(version)
  <> ":"
  <> int.to_string(move)
}

fn keep_credentials(
  database: pog.Connection,
  name: String,
  current: String,
  url: String,
) -> Result(Nil, Refusal) {
  use current <- result.try(
    server_text.read(current) |> result.replace_error(Conflict),
  )
  // This format has no OAuth client or grant settings. Never reinterpret them.
  use <- bool.guard(current.key != catalog.Shared, Error(Conflict))
  use <- bool.guard(current.url == url, Ok(Nil))
  // In addition to refusing an existing connection, the vault binds each key
  // to its exact URL and the gateway checks it before sending it.
  use keys <- result.try(query(sql.server_has_keys(database, name)))
  case keys.rows {
    [row] if !row.present -> Ok(Nil)
    _ -> Error(EndpointHasKeys)
  }
}

fn checked_text(server: Server) -> Result(String, Refusal) {
  use <- bool.guard(!catalog.valid_name(server.name), Error(InvalidServer))
  use <- bool.guard(reserved(server.name), Error(ReservedName))
  use <- bool.guard(!plain_https(server.url), Error(InvalidEndpoint))
  let body = definition_text(server)
  use _ <- result.map(
    server_text.read(body) |> result.replace_error(InvalidServer),
  )
  body
}

fn definition_text(server: Server) -> String {
  json.object([
    #("url", json.string(server.url)),
    #("description", json.string(server.description)),
    #("protocol", json.string(catalog.protocol_text(catalog.Stateless))),
    #("key", json.string("shared")),
    #("tools", json.array(server.tools, tool_json)),
  ])
  |> json.to_string
}

fn reserved(name: String) -> Bool {
  // Hub facilities and the documented built-in integrations.
  list.contains(
    [
      "airflow",
      "atlas",
      "browser",
      "forge",
      "hub",
      "kumonren",
      "sandbox",
      "web",
    ],
    name,
  )
  || string.starts_with(name, "kumonren-")
}

fn plain_https(url: String) -> Bool {
  case catalog.address(url) {
    catalog.Address(transport: catalog.Encrypted, host:, port:, path:) -> {
      let host_url = "https://" <> host
      let base = case string.starts_with(url, host_url <> ":") {
        True -> host_url <> ":" <> int.to_string(port)
        False -> host_url
      }
      { url == base <> path || path == "/" && url == base }
      && plain_host(host)
      && !list.any(string.split(path, "/"), fn(part) {
        part == "." || part == ".."
      })
    }
    catalog.Address(transport: catalog.Plain, ..) -> False
  }
}

fn plain_host(host: String) -> Bool {
  let labels = string.split(host, ".")
  list.all(labels, catalog.valid_name)
  // Some HTTP clients interpret a host ending in a number as an IP address,
  // including a hexadecimal address that looks like a DNS label.
  && case list.last(labels) {
    Ok("0x" <> hex) ->
      hex != "" && !catalog.made_of(hex, "0123456789abcdef", 63)
    Ok(label) -> !catalog.made_of(label, "0123456789", 63)
    Error(Nil) -> False
  }
}

fn tool_json(tool: #(String, String)) -> Json {
  let #(name, description) = tool
  json.object([
    #("name", json.string(name)),
    #("description", json.string(description)),
    #("mode", json.string("ask")),
    #(
      "input_schema",
      json.object([
        #("type", json.string("object")),
        #("additionalProperties", json.bool(False)),
      ]),
    ),
    #("output_schema", json.object([#("type", json.string("string"))])),
  ])
}

fn entry(person: String, server: Server) -> catalog.Entry {
  catalog.Entry(
    name: server.name,
    scope: personal_scope(person),
    audience: catalog.Everybody,
  )
}

fn personal_scope(person: String) -> String {
  "personal/" <> person
}

fn erase_person(
  transaction: pog.Connection,
  person: String,
) -> Result(Nil, storage.Failure) {
  use _ <- result.try(
    sql.lock_catalog_writes(transaction) |> result.map_error(storage.failure),
  )
  let scope = personal_scope(person)
  use _ <- result.try(
    sql.lock_scope_servers(transaction, scope)
    |> result.map_error(storage.failure),
  )
  sql.erase_scope_servers(transaction, scope)
  |> result.map_error(storage.failure)
  |> result.replace(Nil)
}

fn query(returned: Result(value, pog.QueryError)) -> Result(value, Refusal) {
  result.replace_error(returned, Unavailable)
}

fn registry_refusal(refusal: registry.Refusal) -> Refusal {
  case refusal {
    registry.NotFound
    | registry.Invalid(_)
    | registry.DraftExists(_)
    | registry.ReviewBusy(_)
    | registry.VersionNotNext(_)
    | registry.WrongState(_)
    | registry.TextChanged
    | registry.LabelMoved -> Conflict
    registry.TryAgain | registry.Failed(_) -> Unavailable
  }
}
