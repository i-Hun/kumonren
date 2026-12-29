//// Slice: where the gateway finds each server. Which person may use it is
//// decided at each call.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import mcp_hub/catalog
import mcp_hub/gateway_config
import mcp_hub/offered
import mcp_hub/ports
import mcp_hub/vault

/// Names and addresses.
pub fn handle(
  store: ports.Catalog,
  report: fn(String) -> Nil,
) -> Result(List(#(String, String)), ports.StoreError) {
  use servers <- result.map(offered.servers(store, fn(_) { True }, report))
  use #(entry, server) <- list.map(servers)
  #(entry.name, server.url)
}

/// The same for the file of the gateway: it has to know in which header a server
/// of 2025-11-25 wants its key.
pub fn gateway(
  store: ports.Catalog,
  keys: ports.Keys,
  report: fn(String) -> Nil,
) -> Result(List(gateway_config.Server), ports.StoreError) {
  use servers <- result.try(offered.servers(store, fn(_) { True }, report))
  use #(entry, server) <- list.try_map(servers)
  use key_header <- result.map(case server.protocol {
    catalog.Stateless -> Ok(None)
    catalog.WithSession -> key_header(keys, entry.name, server.key)
  })
  let catalog.Server(url:, key:, ..) = server
  gateway_config.Server(name: entry.name, url:, key:, key_header:)
}

fn key_header(
  keys: ports.Keys,
  server: String,
  owner: catalog.KeyOwner,
) -> Result(Option(String), ports.StoreError) {
  case owner {
    catalog.Personal(_) -> Ok(Some(vault.personal_header))
    catalog.Shared -> {
      use sealed <- result.map(keys.find(server, vault.Everybody))
      use sealed <- option.map(sealed)
      sealed.header
    }
  }
}
