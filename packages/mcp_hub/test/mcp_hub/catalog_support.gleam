//// A catalog for tests, without a database.
//// What a text of a server may say, and what the model finds in it.

import gleam/dict
import gleam/list
import gleam/option
import gleam/string
import mcp_hub
import mcp_hub/catalog.{Entry}
import mcp_hub/ports
import mcp_hub/vault

pub const crm =
  "{
  \"url\": \"https://crm.example/mcp\",
  \"protocol\": \"2026-07-28\",
  \"key\": \"shared\",
  \"description\": \"Customers and deals\",
  \"tools\": [
    {
      \"name\": \"find_customer\",
      \"description\": \"Finds a customer by name\",
      \"input_schema\": {\"type\": \"object\", \"x\": [1, 1.5, true, null]},
      \"output_schema\": {\"type\": \"object\", \"properties\": {}},
      \"mode\": \"allow\"
    },
    {
      \"name\": \"delete_customer\",
      \"description\": \"Deletes a customer for good\",
      \"input_schema\": {},
      \"output_schema\": {\"type\": \"string\"},
      \"mode\": \"ask\"
    }
  ]
}"

pub const secret = "a secret of the vault, for tests only"

pub fn vault() -> vault.Vault {
  let assert Ok(vault) = vault.vault(secret)
  vault
}

/// For `crm` and `mail` at this address, the shared key `k` and the keys of `ada`
/// and `bob`, who have their names as keys.
pub fn keys(url: String) -> mcp_hub.Keys {
  let servers = ["crm", "mail"]
  let people = ["ada", "bob"]
  let sealed = fn(server, owner, value) {
    let header = vault.personal_header
    vault.seal(vault(), server, owner, header, url, "Bearer " <> value)
    |> option.from_result
  }
  ports.Keys(
    vault: vault(),
    find: fn(server, owner) {
      let value = case owner {
        vault.Everybody -> "k"
        vault.Person(id:) -> id
      }
      let known =
        list.contains(servers, server) && list.contains(["k", ..people], value)
      case known {
        True -> Ok(sealed(server, owner, value))
        False -> Ok(option.None)
      }
    },
    connected: fn(person) {
      case list.contains(people, person) {
        True -> Ok(list.map(servers, fn(server) { #(server, url) }))
        False -> Ok([])
      }
    },
    keep: fn(_, _, _) { Ok(Nil) },
    forget: fn(_, _) { Ok(True) },
    disconnect: fn(_, _) { Ok(True) },
  )
}

/// The same server, which wants the key of each person.
pub fn personal(text: String) -> String {
  string.replace(text, "\"shared\"", "\"personal\"")
}

pub const mail =
  "{
  \"url\": \"http://mail:8080/mcp\",
  \"protocol\": \"2025-11-25\",
  \"key\": \"shared\",
  \"description\": \"Почта компании\",
  \"tools\": [
    {
      \"name\": \"send\",
      \"description\": \"Отправляет письмо клиенту\",
      \"input_schema\": {},
      \"output_schema\": {\"type\": \"string\"},
      \"mode\": \"ask\"
    }
  ]
}"

/// `crm` belongs to the sales team, `mail` to the company. `broken` has a text
/// that nobody could publish through this module, `empty` has none.
pub fn store() -> mcp_hub.Catalog {
  store_of([#("crm", crm), #("mail", mail), #("broken", "{}")])
}

/// The texts by the names of the servers.
pub fn store_of(texts: List(#(String, String))) -> mcp_hub.Catalog {
  let bodies = dict.from_list(texts)
  ports.Catalog(
    entries: fn() {
      Ok([
        Entry("broken", "installation"),
        Entry("crm", "team/sales"),
        Entry("empty", "installation"),
        Entry("mail", "installation"),
      ])
    },
    body: fn(entry) { Ok(dict.get(bodies, entry.name) |> option.from_result) },
    publish: fn(_, _, _) { Ok(#(1, True)) },
    switch: fn(_, _, _) { Ok(True) },
    switch_all_off: fn() { Ok(4) },
  )
}

pub const everything = ["installation", "team/sales"]
