//// The servers of a scope for whoever manages them, on a fake store.

import gleam/option.{None, Some}
import mcp_hub
import mcp_hub/catalog.{Entry, Everybody, Off, On, Teams}
import mcp_hub/catalog_support
import mcp_hub/ports
import mcp_hub/vault

fn keys() -> ports.Keys {
  let assert Ok(vault) = mcp_hub.vault("ssssssssssssssssssssssssssssssss")
  ports.Keys(
    database: catalog_support.nowhere(),
    vault:,
    ask: fn(_, _) { Error(ports.ProviderSilent) },
    web: fn(_, _) { Error(ports.ProviderSilent) },
    find: fn(server, owner) {
      assert owner == vault.Everybody
      case server {
        "mail" ->
          Ok(
            Some(
              vault.Sealed(
                server:,
                owner:,
                header: "x-key",
                url: "u",
                bytes: <<>>,
              ),
            ),
          )
        _ -> Ok(None)
      }
    },
    connected: fn(_) { Ok([]) },
    left: fn(_) { Ok([]) },
    keep: fn(_, _, _, _, _) { Ok(ports.KeyKept) },
    age: fn(_) { Ok(ports.Fresh) },
    pause: fn() { Nil },
    renew: fn(_, _, _) { Ok(True) },
    drop: fn(_) { Ok(Nil) },
    expire: fn(_) { Ok(Nil) },
  )
}

pub fn each_server_comes_with_its_switch_teams_text_and_header_test() -> Nil {
  let store =
    ports.Catalog(..catalog_support.store(), all: fn(scopes) {
      let assert ["installation" as scope] = scopes
      Ok([
        #(Entry("empty", scope, Teams(["team/sales"])), Off),
        #(Entry("mail", scope, Everybody), On),
      ])
    })
  let assert Ok([empty, mail]) =
    mcp_hub.servers_of(store, keys(), scopes: ["installation"])
  assert empty.name == "empty"
  assert empty.switch == mcp_hub.off
  assert mcp_hub.teams_of(empty.audience) == ["team/sales"]
  assert empty.text == None
  assert empty.key_header == None
  assert mail.switch == mcp_hub.on
  assert mcp_hub.teams_of(mail.audience) == []
  assert mail.text == Some(catalog_support.mail)
  assert mail.key_header == Some("x-key")
}

pub fn a_store_that_does_not_answer_is_not_an_empty_list_test() -> Nil {
  let store =
    ports.Catalog(..catalog_support.store(), all: fn(_) {
      Error(ports.StoreUnavailable)
    })
  assert mcp_hub.servers_of(store, keys(), scopes: ["installation"])
    == Error(mcp_hub.CatalogUnavailable)
}
