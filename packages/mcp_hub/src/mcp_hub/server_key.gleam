//// The key of a server, out of the vault. It goes only to the address that it was
//// given for, and that of a person only with the calls of this person.

import gleam/option.{type Option, None, Some}
import gleam/result
import mcp_hub/catalog.{type Server}
import mcp_hub/ports
import mcp_hub/vault

pub type Refusal {
  /// The server wants the key of the person, and there is none for the address
  /// that it has now.
  NotConnected(server: String)
  /// Also a key that may not go to the server as it is now.
  Store(ports.StoreError)
}

/// The header and the value, or nothing when a server without personal keys has
/// none.
pub fn read(
  keys: ports.Keys,
  name: String,
  server: Server,
  person: String,
) -> Result(Option(#(String, String)), Refusal) {
  let owner = case server.key {
    catalog.Shared -> vault.Everybody
    catalog.Personal -> vault.Person(person)
  }
  use sealed <- result.try(keys.find(name, owner) |> result.map_error(Store))
  case sealed {
    Some(sealed) if sealed.url == server.url ->
      vault.open(keys.vault, sealed)
      |> result.map(fn(value) { Some(#(sealed.header, value)) })
      |> result.replace_error(defect(name, "does not open"))
    Some(_) if server.key == catalog.Shared ->
      Error(defect(name, "is for another address"))
    None if server.key == catalog.Shared -> Ok(None)
    Some(_) | None -> Error(NotConnected(name))
  }
}

fn defect(name: String, why: String) -> Refusal {
  Store(ports.StoreDefect("the key of server " <> name <> " " <> why))
}
