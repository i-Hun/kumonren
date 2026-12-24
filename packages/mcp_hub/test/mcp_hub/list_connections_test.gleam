//// What a person sees of the servers that want their key.

import mcp_hub
import mcp_hub/catalog_support
import mcp_hub/list_connections/handler.{Connection}
import mcp_hub/ports
import storage

fn seen_by(
  person: String,
  scopes: List(String),
  keys: mcp_hub.Keys,
) -> Result(List(handler.Connection), storage.Failure) {
  let store =
    catalog_support.store_of([
      #("crm", catalog_support.personal(catalog_support.crm)),
      #("mail", catalog_support.mail),
      #("broken", "{}"),
    ])
  mcp_hub.person_keys.list(store, keys, scopes, person, fn(_) { Nil })
}

pub fn a_person_sees_which_servers_want_their_key_test() -> Nil {
  let keys = catalog_support.keys("https://crm.example/mcp")
  let crm = Connection("crm", "Customers and deals", connected: _)
  let everything = catalog_support.everything
  // The other one has a key of the person that it does not use now.
  let mail = Connection("mail", "", connected: True)
  assert seen_by("ada", everything, keys) == Ok([crm(True), mail])
  assert seen_by("eve", everything, keys) == Ok([crm(False)])
  // A server of another team is there only with a key to take back.
  assert seen_by("eve", ["installation"], keys) == Ok([])
  assert seen_by("ada", ["installation"], keys)
    == Ok([Connection("crm", "", connected: True), mail])
  // It has moved since the person gave the key.
  let old = catalog_support.keys("https://crm.example/old")
  assert seen_by("ada", everything, old) == Ok([crm(False), mail])
}

pub fn a_store_that_does_not_answer_is_not_an_open_connection_test() -> Nil {
  let away =
    ports.Keys(
      ..catalog_support.keys("https://crm.example/mcp"),
      connected: fn(_) { Error(ports.StoreUnavailable) },
    )
  assert seen_by("ada", catalog_support.everything, away)
    == Error(storage.Unavailable)
}
