//// The way to the provider of a server.

import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleam/uri
import mcp_hub
import mcp_hub/catalog_support
import storage

const back = "https://hub.example/connections/callback/crm"

fn store() -> mcp_hub.Catalog {
  catalog_support.store_of([
    #("crm", catalog_support.personal(catalog_support.crm)),
    #("mail", catalog_support.mail),
    #("broken", "{}"),
  ])
}

pub fn the_address_is_that_of_the_provider_test() -> Nil {
  let begin = fn(person) {
    let assert Ok(Some(#(cookie, address))) =
      mcp_hub.begin_person_sign_in(
        store(),
        catalog_support.everything,
        "crm",
        person,
        back,
      )
    let assert Ok(#("https://login.example/authorize", query)) =
      string.split_once(address, "?")
    let assert Ok(fields) = uri.parse_query(query)
    let assert Ok(#(state, fields)) = list.key_pop(fields, "state")
    let assert Ok(#(challenge, fields)) = list.key_pop(fields, "code_challenge")
    // Neither tells what the cookie holds.
    assert !string.contains(address, cookie)
    assert string.length(state) == 43
    assert string.length(challenge) == 43
    assert state != challenge
    #(cookie, state, fields)
  }
  let #(cookie, state, fields) = begin("ada")
  assert fields
    == [
      #("response_type", "code"),
      #("client_id", "kumonren"),
      #("redirect_uri", back),
      #("code_challenge_method", "S256"),
      #("resource", "https://crm.example/mcp"),
      #("scope", "mcp"),
    ]
  let #(other_cookie, other_state, _) = begin("ada")
  assert cookie != other_cookie
  assert state != other_state
}

pub fn only_a_server_with_personal_keys_has_a_sign_in_test() -> Nil {
  let begin = fn(scopes, server) {
    mcp_hub.begin_person_sign_in(store(), scopes, server, "ada", back)
  }
  assert begin(catalog_support.everything, "mail") == Ok(None)
  assert begin(catalog_support.everything, "broken") == Ok(None)
  assert begin(catalog_support.everything, "empty") == Ok(None)
  assert begin(catalog_support.everything, "nobody") == Ok(None)
  // A server of another team does not exist.
  assert begin(["installation"], "crm") == Ok(None)
}

pub fn a_store_that_is_away_is_no_missing_server_test() -> Nil {
  let away = catalog_support.away()
  assert mcp_hub.begin_person_sign_in(
      away,
      ["installation"],
      "crm",
      "ada",
      back,
    )
    == Error(storage.Unavailable)
}
