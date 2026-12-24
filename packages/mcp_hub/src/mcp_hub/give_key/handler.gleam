//// Slice: the key of a server of 2025-11-25, for the request of the hub to the
//// gateway. The gateway greets such a server before it asks the hub, and the
//// server wants the key then. Any other key waits for that question.

import gleam/bool
import gleam/option.{type Option, None}
import gleam/result
import mcp_hub/catalog
import mcp_hub/gateway_config
import mcp_hub/ports
import mcp_hub/server_key

/// A header that only the gateway reads. `protocol` is the version of MCP that the
/// server speaks.
pub fn handle(
  keys: ports.Keys,
  server: String,
  url: String,
  protocol: String,
) -> Result(Option(#(String, String)), ports.StoreError) {
  use <- bool.guard(
    protocol != catalog.protocol_text(catalog.WithSession),
    Ok(None),
  )
  use key <- result.map(server_key.read(keys, server, url))
  use #(_, value) <- option.map(key)
  gateway_config.key_for_gateway(url, value)
}
