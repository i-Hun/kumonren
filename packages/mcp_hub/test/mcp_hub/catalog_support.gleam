//// A catalog for tests, without a database.
//// What a text of a server may say, and what the model finds in it.

import gleam/dict
import gleam/option
import mcp_hub
import mcp_hub/catalog.{Entry}
import mcp_hub/ports
import mcp_hub/vault

pub const crm =
  "{
  \"url\": \"https://crm.example/mcp\",
  \"protocol\": \"2026-07-28\",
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

/// One key for `crm` and one for `mail`, kept for this address.
pub fn keys(url: String) -> mcp_hub.Keys {
  let sealed = fn(server) {
    vault.seal(vault(), server, "authorization", url, "Bearer k")
    |> option.from_result
  }
  ports.Keys(
    vault: vault(),
    find: fn(server) {
      case server {
        "crm" | "mail" -> Ok(sealed(server))
        _ -> Ok(option.None)
      }
    },
    keep: fn(_, _, _) { Ok(Nil) },
    forget: fn(_, _) { Ok(ports.KeyForgotten) },
  )
}

pub const mail =
  "{
  \"url\": \"http://mail:8080/mcp\",
  \"protocol\": \"2025-11-25\",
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
  let bodies =
    dict.from_list([#("crm", crm), #("mail", mail), #("broken", "{}")])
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
    publish: fn(_, _, _) { Ok(ports.NewVersion(1)) },
    switch: fn(_, _, _) { Ok(ports.Switched) },
    offers: fn(_, _) { True },
    switch_all_off: fn() { Ok(4) },
  )
}

pub const everything = ["installation", "team/sales"]
