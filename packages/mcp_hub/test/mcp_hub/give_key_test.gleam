//// The key that goes to the gateway together with a call.

import gleam/option.{type Option, None, Some}
import mcp_hub
import mcp_hub/catalog_support
import mcp_hub/ports
import mcp_hub/vault

fn key_for(
  tool: String,
  keys: mcp_hub.Keys,
) -> Result(Option(#(String, String)), mcp_hub.CatalogRefusal) {
  let assert Ok(tool) =
    mcp_hub.describe_tool(
      catalog_support.store(),
      catalog_support.everything,
      tool,
    )
  mcp_hub.key_for_gateway(keys, tool, person: "ada")
}

/// For servers that want the key of each person.
fn personal_key_for(
  tool: String,
  keys: mcp_hub.Keys,
  person: String,
) -> Result(Option(#(String, String)), mcp_hub.CatalogRefusal) {
  let store =
    catalog_support.store_of([
      #("crm", catalog_support.personal(catalog_support.crm)),
      #("mail", catalog_support.personal(catalog_support.mail)),
    ])
  let assert Ok(tool) =
    mcp_hub.describe_tool(store, catalog_support.everything, tool)
  mcp_hub.key_for_gateway(keys, tool, person:)
}

const mail = "http://mail:8080/mcp"

pub fn the_key_of_an_older_server_names_its_address_test() -> Nil {
  // The gateway knows the server by the same digest of its place.
  assert key_for("mail/send", catalog_support.keys(mail))
    == Ok(Some(#("x-kumonren-key", "6981a4d3052ca9d1 Bearer k")))
}

pub fn a_newer_server_waits_for_the_question_of_the_gateway_test() -> Nil {
  let keys = catalog_support.keys("https://crm.example/mcp")
  assert key_for("crm/find_customer", keys) == Ok(None)
}

pub fn a_stateless_personal_header_never_uses_the_shared_key_test() -> Nil {
  let header = fn(text, user) {
    let store = catalog_support.store_of([#("crm", text)])
    let assert Ok(tool) =
      mcp_hub.describe_tool(
        store,
        catalog_support.everything,
        "crm/find_customer",
      )
    let keys = catalog_support.keys("https://crm.example/mcp")
    mcp_hub.personal_header(keys, tool.server, tool.about, user)
  }
  let personal = catalog_support.personal(catalog_support.crm)
  assert header(personal, "ada") == Ok(#("authorization", "Bearer ada"))
  assert header(personal, "bob") == Ok(#("authorization", "Bearer bob"))
  let assert Error(_) = header(personal, "eve")
  let assert Error(_) = header(catalog_support.crm, "ada")
  Nil
}

pub fn direct_calls_reject_shared_and_session_servers_before_reading_keys_test() -> Nil {
  let keys =
    ports.Keys(
      ..catalog_support.keys(mail),
      find: fn(_, _) { panic as "read a shared key" },
      find_grant: fn(_, _) { panic as "read a session key" },
    )
  let store =
    catalog_support.store_of([
      #("crm", catalog_support.crm),
      #("mail", catalog_support.personal(catalog_support.mail)),
    ])
  let call = fn(reference) {
    let assert Ok(tool) =
      mcp_hub.describe_tool(store, catalog_support.everything, reference)
    mcp_hub.personal_call(keys, tool.server, tool.about, "ada")
  }
  let assert Error(_) = call("crm/find_customer")
  let assert Error(_) = call("mail/send")
  Nil
}

pub fn a_server_without_a_key_is_called_without_one_test() -> Nil {
  let keys =
    ports.Keys(..catalog_support.keys(mail), find: fn(_, _) { Ok(None) })
  assert key_for("mail/send", keys) == Ok(None)
}

pub fn a_key_that_may_not_go_out_stops_the_call_test() -> Nil {
  let old = catalog_support.keys("http://mail:8080/old")
  let broken = fn(why) {
    Error(mcp_hub.CatalogBroken("the key of server mail " <> why))
  }
  assert key_for("mail/send", old) == broken("is for another address")
  let assert Ok(other) = vault.vault("another secret of the vault, 32 bytes")
  let locked = ports.Keys(..catalog_support.keys(mail), vault: other)
  assert key_for("mail/send", locked) == broken("does not open")
  let away =
    ports.Keys(..locked, find: fn(_, _) { Error(ports.StoreUnavailable) })
  assert key_for("mail/send", away) == Error(mcp_hub.CatalogUnavailable)
}

pub fn each_person_calls_with_their_own_key_test() -> Nil {
  let key = personal_key_for("mail/send", catalog_support.keys(mail), _)
  assert key("ada")
    == Ok(Some(#("x-kumonren-key", "080de6913e258669 Bearer ada")))
  assert key("bob")
    == Ok(Some(#("x-kumonren-key", "080de6913e258669 Bearer bob")))
}

/// There is a shared key too, and nobody gets it in place of their own.
pub fn without_a_key_of_the_person_the_call_stops_test() -> Nil {
  let absent = fn(server) { Error(mcp_hub.NotConnected(server)) }
  assert personal_key_for("mail/send", catalog_support.keys(mail), "eve")
    == absent("mail")
  // Also when the gateway would get the key later.
  let crm = catalog_support.keys("https://crm.example/mcp")
  assert personal_key_for("crm/find_customer", crm, "ada") == Ok(None)
  assert personal_key_for("crm/find_customer", crm, "eve") == absent("crm")
  // The server has moved, and the person gave the key for the old address.
  let old = catalog_support.keys("http://mail:8080/old")
  assert personal_key_for("mail/send", old, "ada") == absent("mail")
}
