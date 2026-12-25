//// Slice: the servers that want a key of each person, and whether this person has
//// given theirs. They see every key that is kept for them.

import gleam/list
import gleam/result
import mcp_hub/catalog
import mcp_hub/offered
import mcp_hub/ports

pub type Command {
  /// `scopes` are those whose servers the person may use.
  Command(scopes: List(String), person: String)
}

pub type Connection {
  /// Not connected is also whoever gave the key for another address. There is no
  /// description when the person has a key and may not use the server now.
  Connection(
    server: String,
    description: String,
    connected: Bool,
    /// A person of a company gets it with their sign-in, unless they left it.
    at_sign_in: Bool,
  )
}

pub fn handle(
  store: ports.Catalog,
  keys: ports.Keys,
  command: Command,
  report: fn(String) -> Nil,
) -> Result(List(Connection), ports.StoreError) {
  let which = fn(entry: catalog.Entry) {
    list.contains(command.scopes, entry.scope)
  }
  use servers <- result.try(offered.servers(store, which, report))
  use left <- result.try(keys.left(command.person))
  use connected <- result.map(keys.connected(command.person))
  let wanting =
    list.filter_map(servers, fn(found) {
      let #(entry, server) = found
      case server.key {
        catalog.Shared -> Error(Nil)
        catalog.Personal(sign_in) -> {
          let connected = list.contains(connected, #(entry.name, server.url))
          Ok(Connection(
            entry.name,
            server.description,
            connected:,
            at_sign_in: sign_in.at_sign_in && !list.contains(left, entry.name),
          ))
        }
      }
    })
  let others =
    list.filter_map(connected, fn(kept) {
      case list.any(wanting, fn(one) { one.server == kept.0 }) {
        True -> Error(Nil)
        False -> Ok(Connection(kept.0, "", connected: True, at_sign_in: False))
      }
    })
  list.append(wanting, others)
}
