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
  mcp_hub.key_for_gateway(keys, tool)
}

const mail = "http://mail:8080/mcp"

pub fn the_key_of_an_older_server_names_its_address_test() -> Nil {
  // The gateway knows the server by the same digest of its address.
  assert key_for("mail/send", catalog_support.keys(mail))
    == Ok(Some(#("x-kumonren-key", "6981a4d3052ca9d1 Bearer k")))
}

pub fn a_newer_server_waits_for_the_question_of_the_gateway_test() -> Nil {
  let keys = catalog_support.keys("https://crm.example/mcp")
  assert key_for("crm/find_customer", keys) == Ok(None)
}

pub fn a_server_without_a_key_is_called_without_one_test() -> Nil {
  let keys = ports.Keys(..catalog_support.keys(mail), find: fn(_) { Ok(None) })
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
  let away = ports.Keys(..locked, find: fn(_) { Error(ports.StoreUnavailable) })
  assert key_for("mail/send", away) == Error(mcp_hub.CatalogUnavailable)
}
