//// The registry definitions in use for MCP servers.

import gleam/bool
import gleam/dict
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import mcp_hub/catalog.{type Entry}
import mcp_hub/ports
import pog
import registry

pub const label = "current"

pub fn record(entry: Entry) -> registry.Record {
  registry.Record(
    scope: entry.scope,
    kind: registry.McpServer,
    name: entry.name,
  )
}

pub fn definition(
  database: pog.Connection,
  entry: Entry,
) -> Result(#(registry.Version, String), registry.Refusal) {
  registry.read_version(
    registry.postgres(database),
    [entry.scope],
    record(entry),
    registry.Labelled(label),
  )
}

pub fn current(
  database: pog.Connection,
  entry: Entry,
) -> Result(Option(String), ports.StoreError) {
  definition(database, entry)
  |> result.map(fn(definition) { Some(definition.1) })
  |> result.try_recover(fn(refusal) {
    use <- bool.guard(refusal == registry.NotFound, Ok(None))
    Error(refusal)
  })
  |> result.map_error(store_error)
}

/// The current text of many servers in one query.
pub fn current_many(
  database: pog.Connection,
  entries: List(Entry),
) -> Result(List(#(Entry, Option(String))), ports.StoreError) {
  use <- bool.guard(entries == [], Ok([]))
  use found <- result.map(
    registry.read_labelled_many(
      registry.postgres(database),
      scopes: list.map(entries, fn(entry) { entry.scope }) |> list.unique,
      kind: registry.McpServer,
      records: list.map(entries, fn(entry) { #(entry.scope, entry.name) }),
      label:,
    )
    |> result.map_error(store_error),
  )
  let texts =
    list.fold(found, dict.new(), fn(texts, found) {
      let #(listed, _, text) = found
      dict.insert(texts, #(listed.scope, listed.name), text)
    })
  use entry <- list.map(entries)
  #(entry, dict.get(texts, #(entry.scope, entry.name)) |> option.from_result)
}

pub fn store_error(refusal: registry.Refusal) -> ports.StoreError {
  case refusal {
    // Somebody changed the record in the registry at the same moment.
    registry.TryAgain
    | registry.VersionNotNext(_)
    | registry.WrongState(_)
    | registry.TextChanged
    | registry.LabelMoved -> ports.StoreUnavailable
    registry.Failed(detail:) -> ports.StoreDefect(detail)
    registry.Invalid(_)
    | registry.NotFound
    | registry.DraftExists(_)
    | registry.ReviewBusy(_) ->
      ports.StoreDefect("registry: " <> string.inspect(refusal))
  }
}
