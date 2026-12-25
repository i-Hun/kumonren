//// Which server a person passes after their sign-in, and which are left out.

import gleam/list
import gleam/option.{None, Some}
import gleam/string
import mcp_hub
import mcp_hub/catalog_support
import mcp_hub/ports
import mcp_hub/sign_in
import mcp_hub/vault
import storage

const crm_url = "https://crm.example/mcp"

/// Both servers want the key of each person.
fn both() -> mcp_hub.Catalog {
  catalog_support.store_of([
    #("crm", catalog_support.personal(catalog_support.crm)),
    #("mail", catalog_support.personal(catalog_support.mail)),
  ])
}

/// The server, those that had their turn, and whether the address fits.
fn next(
  store: mcp_hub.Catalog,
  keys: mcp_hub.Keys,
  tried: List(String),
) -> Result(option.Option(#(String, List(String))), storage.Failure) {
  let scopes = catalog_support.everything
  let found =
    mcp_hub.person_keys.next(
      store,
      keys,
      scopes,
      "eve",
      tried,
      "https://hub.example/back/",
      fn(_) { Nil },
    )
  case found {
    Error(failure) -> Error(failure)
    Ok(None) -> Ok(None)
    Ok(Some(next)) -> {
      assert string.starts_with(
        next.address,
        "https://login.example/authorize?",
      )
      assert string.contains(next.address, "back%2F" <> next.server <> "&")
      assert next.attempt != ""
      Ok(Some(#(next.server, next.tried)))
    }
  }
}

pub fn each_server_has_one_turn_test() -> Nil {
  let keys = catalog_support.keys(crm_url)
  assert next(both(), keys, []) == Ok(Some(#("crm", ["crm"])))
  assert next(both(), keys, ["crm"]) == Ok(Some(#("mail", ["mail", "crm"])))
  assert next(both(), keys, ["mail", "crm"]) == Ok(None)
}

pub fn who_leaves_a_server_out_test() -> Nil {
  let keys = catalog_support.keys(crm_url)
  let left = ports.Keys(..keys, left: fn(_) { Ok(["crm"]) })
  assert next(both(), left, []) == Ok(Some(#("mail", ["mail"])))
  let by_button =
    catalog_support.store_of([
      #("crm", catalog_support.by_button(catalog_support.crm)),
      #("mail", catalog_support.mail),
    ])
  assert next(by_button, keys, []) == Ok(None)
  let away = ports.Keys(..keys, left: fn(_) { Error(ports.StoreUnavailable) })
  assert next(both(), away, []) == Error(storage.Unavailable)
}

/// Keys of Eve for the first server, as old as `age`, and the answer of its
/// provider to the refresh token.
fn with_key(
  age: ports.Age,
  answer: Result(String, ports.ProviderError),
) -> mcp_hub.Keys {
  let keys = catalog_support.keys(crm_url)
  let grant = catalog_support.grant("at-1", Some("rt-1"))
  ports.Keys(
    ..keys,
    age: fn(_) { Ok(age) },
    ask: fn(_, _) { answer },
    find: fn(server, owner) {
      case server {
        "crm" -> {
          let assert Ok(sealed) =
            vault.seal(
              keys.vault,
              server,
              owner,
              vault.personal_header,
              crm_url,
              sign_in.grant_to_text(grant),
            )
          Ok(Some(sealed))
        }
        _ -> Ok(None)
      }
    },
  )
}

pub fn a_key_that_holds_needs_no_browser_test() -> Nil {
  let skipped = Ok(Some(#("mail", ["mail", "crm"])))
  let renewed = "{\"access_token\":\"at-2\",\"token_type\":\"Bearer\"}"
  list.each(
    [
      with_key(ports.Fresh, Error(ports.GrantOver)),
      with_key(ports.Old, Ok(renewed)),
      // Nobody knows whether it holds, and the person is not kept waiting.
      with_key(ports.Old, Error(ports.ProviderSilent)),
      with_key(ports.Asked, Error(ports.GrantOver)),
    ],
    fn(keys) {
      assert next(both(), keys, []) == skipped
    },
  )
  // The last session at the provider is over, and the key with it.
  let over = with_key(ports.Old, Error(ports.GrantOver))
  assert next(both(), over, []) == Ok(Some(#("crm", ["crm"])))
}
