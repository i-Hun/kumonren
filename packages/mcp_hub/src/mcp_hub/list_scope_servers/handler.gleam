//// Slice: every server of some scopes for whoever manages them, also those that are
//// switched off or have no text in use. No key leaves: only the header of the
//// one for everybody.

import gleam/list
import gleam/option.{type Option}
import gleam/result
import mcp_hub/catalog.{type Audience, type Switch}
import mcp_hub/ports
import mcp_hub/vault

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
  use entries <- result.try(store.all(scopes))
  list.try_map(entries, fn(found) {
    let #(entry, switch) = found
    use text <- result.try(store.body(entry))
    use key <- result.map(keys.find(entry.name, vault.Everybody))
    Server(
      name: entry.name,
      switch:,
      audience: entry.audience,
      text:,
      key_header: option.map(key, fn(sealed) { sealed.header }),
    )
  })
}
