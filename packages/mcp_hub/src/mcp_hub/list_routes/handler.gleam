//// Slice: where the gateway finds each server. Which person may use it is
//// decided at each call.

import gleam/list
import gleam/result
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
