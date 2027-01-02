//// Slice: every server of some scopes for whoever manages them, also those that are
//// switched off or have no text in use. No key leaves: only the header of the
//// one for everybody.

import gleam/bool
import gleam/dict
import gleam/list
import gleam/option.{type Option}
import gleam/result
import mcp_hub/catalog.{type Audience, type Switch}
import mcp_hub/ports

pub type Server {
  Server(
    name: String,
    switch: Switch,
    audience: Audience,
    /// The text in use, as it was published.
    text: Option(String),
    /// The header of the shared key or of the secret of our client.
    key_header: Option(String),
  )
}

/// By name.
pub fn handle(
  store: ports.Catalog,
  keys: ports.Keys,
  scopes: List(String),
) -> Result(List(Server), ports.StoreError) {
  use found <- result.try(store.all(scopes))
  use <- bool.guard(found == [], Ok([]))
  let entries = list.map(found, fn(one) { one.0 })
  use texts <- result.try(store.bodies(entries))
  use headers <- result.map(
    keys.headers(list.map(entries, fn(entry) { entry.name })),
  )
  let texts = dict.from_list(texts)
  let headers = dict.from_list(headers)
  use #(entry, switch) <- list.map(found)
  Server(
    name: entry.name,
    switch:,
    audience: entry.audience,
    text: dict.get(texts, entry) |> result.unwrap(option.None),
    key_header: dict.get(headers, entry.name) |> option.from_result,
  )
}
