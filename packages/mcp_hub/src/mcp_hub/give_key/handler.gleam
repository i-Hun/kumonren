//// Slice: whether a call of a tool can have its key, before a person is asked about
//// it, and the key itself when the gateway needs it with the call. The gateway greets
//// a server of 2025-11-25 before it asks the hub, and the server wants the key then.
//// Any other key waits for that question.

import gleam/option.{type Option, None, Some}
import gleam/result
import mcp_hub/catalog.{type Server}
import mcp_hub/gateway_config
import mcp_hub/key_version
import mcp_hub/ports
import mcp_hub/renewal
import mcp_hub/server_key

/// The header of one call by the hub, and what to run if the server refuses it.
pub type CallKey {
  CallKey(
    header: Option(#(String, String)),
    /// The header for a request that the hub sends itself: only a person's key
    /// of a stateless server.
    own: Option(#(String, String)),
    /// Binds a refreshable grant to a stateless gateway decision.
    meta: Option(#(String, String)),
    refused: fn() -> Result(Nil, server_key.Refusal),
  )
}

/// Pauses while another call renews the key of the same person: together about as
/// long as a question to a provider lasts.
const pauses = 25

/// The header for a stateless call by the hub itself, not through the gateway.
/// The same renewal and address checks apply, but shared keys are never read.
pub fn personal_header(
  keys: ports.Keys,
  name: String,
  server: Server,
  person: String,
) -> Result(#(String, String), server_key.Refusal) {
  use call <- result.try(personal_call(keys, name, server, person))
  option.to_result(call.own, server_key.NotConnected(name))
}

/// Check eligibility before opening a shared key or renewing a session key.
pub fn personal_call(
  keys: ports.Keys,
  name: String,
  server: Server,
  person: String,
) -> Result(CallKey, server_key.Refusal) {
  case server.key, server.protocol {
    catalog.Personal(_), catalog.Stateless ->
      personal(keys, name, server, person, False)
    catalog.Shared, catalog.Stateless
    | catalog.Shared, catalog.WithSession
    | catalog.Personal(_), catalog.WithSession
    -> Error(server_key.NotConnected(name))
  }
}

/// The key of a call that the hub is about to make through the gateway. The
/// header and the key to watch come from one read. The gateway gets the key of a
/// stateless server later, at its decision, which takes only the same one.
pub fn for_call(
  keys: ports.Keys,
  name: String,
  server: Server,
  person: String,
) -> Result(CallKey, server_key.Refusal) {
  case server.key {
    catalog.Shared -> {
      use key <- result.map(server_key.read(keys, name, server, person))
      let refused = fn() { Ok(Nil) }
      CallKey(header: for_gateway(server, key), own: None, meta: None, refused:)
    }
    catalog.Personal(_) -> personal(keys, name, server, person, True)
  }
}

fn personal(
  keys: ports.Keys,
  name: String,
  server: Server,
  person: String,
  through_gateway: Bool,
) -> Result(CallKey, server_key.Refusal) {
  use _ <- result.try(renewal.fresh(keys, name, server.url, person, pauses))
  use #(sealed, grant, version) <- result.map(server_key.grant(
    keys,
    name,
    server.url,
    person,
  ))
  let key = Some(server_key.header(sealed, grant))
  let own = case server.protocol {
    catalog.Stateless -> key
    catalog.WithSession -> None
  }
  let #(meta, refused) = case grant.refresh {
    None -> #(None, fn() { Ok(Nil) })
    Some(_) -> {
      let meta = case through_gateway && server.protocol == catalog.Stateless {
        True -> Some(key_version.of(version))
        False -> None
      }
      let refused = fn() {
        keys.expire(name, person, version) |> result.map_error(server_key.Store)
      }
      #(meta, refused)
    }
  }
  CallKey(header: for_gateway(server, key), own:, meta:, refused:)
}

fn for_gateway(
  server: Server,
  key: Option(#(String, String)),
) -> Option(#(String, String)) {
  case server.protocol {
    catalog.Stateless -> None
    catalog.WithSession -> {
      use #(_, value) <- option.map(key)
      gateway_config.key_for_gateway(server, value)
    }
  }
}
