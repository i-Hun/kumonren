//// Slice: whether a call of a tool can have its key, before a person is asked about
//// it, and the key itself when the gateway needs it with the call. The gateway greets
//// a server of 2025-11-25 before it asks the hub, and the server wants the key then.
//// Any other key waits for that question.

import gleam/option.{type Option, None}
import gleam/result
import mcp_hub/catalog.{type Server}
import mcp_hub/gateway_config
import mcp_hub/give_key/renewal
import mcp_hub/ports
import mcp_hub/server_key

pub type Command {
  Command(name: String, server: Server, person: String)
}

/// Pauses while another call renews the key of the same person: together about as
/// long as a question to a provider lasts.
const pauses = 25

/// A header that only the gateway reads.
pub fn handle(
  keys: ports.Keys,
  command: Command,
) -> Result(Option(#(String, String)), server_key.Refusal) {
  let Command(name:, server:, person:) = command
  use _ <- result.try(case server.key {
    catalog.Shared -> Ok(Nil)
    catalog.Personal(_) ->
      renewal.fresh(keys, name, server.url, person, pauses)
  })
  use key <- result.map(server_key.read(keys, name, server, person))
  case server.protocol {
    catalog.Stateless -> None
    catalog.WithSession -> {
      use #(_, value) <- option.map(key)
      gateway_config.key_for_gateway(server, value)
    }
  }
}
