//// Slice: the servers that want a key of each person, and whether this person has
//// given theirs.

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
  /// Not connected is also whoever gave the key for another address.
  Connection(server: String, description: String, connected: Bool)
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
  use connected <- result.map(keys.connected(command.person))
  use #(entry, server) <- list.filter_map(servers)
  case server.key {
    catalog.Shared -> Error(Nil)
    catalog.Personal -> {
      let connected = list.contains(connected, #(entry.name, server.url))
      Ok(Connection(entry.name, server.description, connected:))
    }
  }
}
