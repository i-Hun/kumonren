//// Slice: after a person signed in to the hub, the next server that wants a key of
//// theirs and where the browser goes for it. Nobody presses a button for this.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import mcp_hub/catalog.{type Server, type SignIn}
import mcp_hub/offered
import mcp_hub/ports
import mcp_hub/renewal
import mcp_hub/server_key
import mcp_hub/sign_in.{type Attempt}

pub type Command {
  Command(
    /// Those whose servers the person may use.
    scopes: List(String),
    person: String,
    /// The servers that had their turn since the person signed in.
    tried: List(String),
    /// The address of a server is this and its name.
    callback: String,
  )
}

pub type Next {
  Next(server: String, attempt: Attempt, address: String, tried: List(String))
}

pub fn handle(
  store: ports.Catalog,
  keys: ports.Keys,
  command: Command,
  report: fn(String) -> Nil,
) -> Result(Option(Next), ports.StoreError) {
  use left <- result.try(keys.left(command.person))
  let which = fn(entry: catalog.Entry) {
    list.contains(command.scopes, entry.scope)
    && !list.contains(left, entry.name)
    && !list.contains(command.tried, entry.name)
  }
  use servers <- result.map(offered.servers(store, which, report))
  list.filter_map(servers, fn(found) {
    let #(entry, server) = found
    case server.key {
      catalog.Personal(sign_in) if sign_in.at_sign_in ->
        Ok(#(entry.name, server, sign_in))
      catalog.Personal(_) | catalog.Shared -> Error(Nil)
    }
  })
  |> first(keys, command, _, command.tried)
}

/// A key that holds needs no browser. It is renewed here, and when the provider
/// takes it no more, as after the end of its last session, there is none.
fn first(
  keys: ports.Keys,
  command: Command,
  waiting: List(#(String, Server, SignIn)),
  tried: List(String),
) -> Option(Next) {
  case waiting {
    [] -> None
    [#(name, server, provider), ..rest] -> {
      let tried = [name, ..tried]
      let person = command.person
      let wanted = case renewal.fresh(keys, name, server.url, person, 0) {
        Error(server_key.NotConnected(_)) -> True
        // Nobody can tell now. The person still has the button.
        Ok(Nil) | Error(server_key.Store(_)) -> False
      }
      use <- bool.lazy_guard(!wanted, fn() { first(keys, command, rest, tried) })
      let attempt = sign_in.new()
      let back = command.callback <> name
      let address =
        sign_in.address(attempt, name, person, server.url, provider, back)
      Some(Next(server: name, attempt:, address:, tried:))
    }
  }
}
