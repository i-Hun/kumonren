//// Slice: where the gateway finds each server. Which person may use it is
//// decided at each call.

import gleam/list
import gleam/option.{None}
import gleam/result
import mcp_hub/catalog
import mcp_hub/gateway_config
import mcp_hub/offered
import mcp_hub/ports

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
  use sealed <- result.map(case server.protocol {
    catalog.Stateless -> Ok(None)
    catalog.WithSession -> keys.find(entry.name)
  })
  gateway_config.Server(
    name: entry.name,
    url: server.url,
    key_header: option.map(sealed, fn(sealed) { sealed.header }),
  )
}
