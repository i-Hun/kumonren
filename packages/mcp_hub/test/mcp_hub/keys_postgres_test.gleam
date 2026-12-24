//// The keys of servers on a real PostgreSQL.

import audit
import gleam/dict
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import mcp_hub
import mcp_hub/catalog_support
import mcp_hub/ports
import mcp_hub/support
import mcp_hub/vault

pub fn a_new_key_takes_the_place_of_the_last_test() -> Nil {
  use _, db <- support.with_store
  let catalog = mcp_hub.catalog(db)
  let assert Ok(secret) = mcp_hub.vault(string.repeat("s", 32))
  let keys = mcp_hub.keys(db, secret)
  let server = support.fresh_name()
  let keep = fn(header, value) {
    mcp_hub.keep_server_key(
      catalog,
      keys,
      scope: "installation",
      server:,
      header:,
      value:,
      person: "ada",
    )
  }
  assert keep("x-key", "one") == Error(mcp_hub.NoSuchServer)
  let assert Ok(_) =
    mcp_hub.publish_server(
      catalog,
      "installation",
      server,
      catalog_support.crm,
      person: "ada",
    )
  assert keys.find(server) == Ok(None)
  assert keep("x-key", "one") == Ok("https://crm.example/mcp")
  assert keep("authorization", "two") == Ok("https://crm.example/mcp")
  let assert Ok(Some(sealed)) = keys.find(server)
  assert sealed.header == "authorization"
  assert vault.open(keys.vault, sealed) == Ok("two")
  // The server moves, and gets its key again for the new address.
  let moved = string.replace(catalog_support.crm, "crm.example", "new.example")
  let assert Ok(_) =
    mcp_hub.publish_server(catalog, "installation", server, moved, "ada")
  let assert Ok(Some(sealed)) = keys.find(server)
  assert sealed.url == "https://crm.example/mcp"
  assert keep("x-key", "three") == Ok("https://new.example/mcp")
  let assert Ok(Some(sealed)) = keys.find(server)
  assert sealed.url == "https://new.example/mcp"
  assert vault.open(keys.vault, sealed) == Ok("three")
  let forget = mcp_hub.forget_server_key(keys, scope: _, server:, person: "bob")
  assert forget("team/other") == Ok(ports.NoKey)
  assert forget("installation") == Ok(mcp_hub.key_forgotten)
  assert forget("installation") == Ok(ports.NoKey)
  assert keys.find(server) == Ok(None)
  // The log names who and which server, and nothing else.
  let assert Ok(actions) = audit.actions(db, after: 0, limit: 100_000)
  let mine =
    list.filter_map(actions, fn(recorded) {
      let audit.Action(actor:, name:, facts:, ..) = recorded.action
      case
        dict.get(facts, "server") == Ok(audit.Code(server))
        && string.starts_with(name, "mcp.")
      {
        True -> Ok(#(actor, name, dict.size(facts)))
        False -> Error(Nil)
      }
    })
  let ada = audit.Person("ada")
  assert mine
    == [
      #(ada, "mcp.key_kept", 1),
      #(ada, "mcp.key_kept", 1),
      #(ada, "mcp.key_kept", 1),
      #(audit.Person("bob"), "mcp.key_forgotten", 1),
    ]
}
