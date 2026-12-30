//// What may be a key of a server, and how it stands in the table.

import gleam/bit_array
import gleam/erlang/process
import gleam/list
import gleam/result
import gleam/string
import mcp_hub
import mcp_hub/catalog_support
import mcp_hub/ports
import mcp_hub/vault.{type Sealed, Sealed}

type NothingKept {
  NothingKept
}

/// Keeps what comes, and gives it to the test.
fn keep(
  server: String,
  header: String,
  value: String,
) -> #(
  Result(String, mcp_hub.CatalogRefusal),
  Result(#(Sealed, String), NothingKept),
) {
  let scope = case server {
    "crm" -> "team/sales"
    _ -> "installation"
  }
  keep_in(scope, server, header, value)
}

fn keep_in(
  scope: String,
  server: String,
  header: String,
  value: String,
) -> #(
  Result(String, mcp_hub.CatalogRefusal),
  Result(#(Sealed, String), NothingKept),
) {
  keep_with(catalog_support.store(), scope, server, header, value)
}

fn keep_with(
  store: mcp_hub.Catalog,
  scope: String,
  server: String,
  header: String,
  value: String,
) -> #(
  Result(String, mcp_hub.CatalogRefusal),
  Result(#(Sealed, String), NothingKept),
) {
  let kept = process.new_subject()
  let keys =
    ports.Keys(
      ..catalog_support.keys("http://not-used"),
      find: fn(_, _) { Error(ports.StoreUnavailable) },
      keep: fn(sealed, _, _, _, person) {
        process.send(kept, #(sealed, person))
        Ok(ports.KeyKept)
      },
    )
  let outcome =
    mcp_hub.keep_server_key(
      store,
      keys,
      scope:,
      server:,
      header:,
      value:,
      person: "ada",
    )
  #(outcome, process.receive(kept, 0) |> result.replace_error(NothingKept))
}

pub fn a_key_is_encrypted_for_its_server_and_address_test() -> Nil {
  let assert #(Ok("https://crm.example/mcp"), Ok(#(sealed, "ada"))) =
    keep("crm", "Authorization", "Bearer s3cret")
  assert sealed.server == "crm"
  assert sealed.header == "authorization"
  assert sealed.url == "https://crm.example/mcp"
  assert !string.contains(string.inspect(sealed), "s3cret")
  assert bit_array.byte_size(sealed.bytes) == 12 + 16 + 13
  assert vault.open(catalog_support.vault(), sealed) == Ok("Bearer s3cret")
  // Whoever can write to the table cannot send the key elsewhere.
  let open = vault.open(catalog_support.vault(), _)
  assert open(Sealed(..sealed, url: "https://evil.example/mcp"))
    == Error(vault.NotOpened)
  assert open(Sealed(..sealed, server: "mail")) == Error(vault.NotOpened)
  assert open(Sealed(..sealed, header: "x-key")) == Error(vault.NotOpened)
  assert open(Sealed(..sealed, owner: vault.Person("ada")))
    == Error(vault.NotOpened)
}

pub fn the_key_of_one_person_opens_for_nobody_else_test() -> Nil {
  let seal = fn(owner) {
    let url = "https://crm.example/mcp"
    vault.seal(catalog_support.vault(), "crm", owner, "authorization", url, "k")
  }
  let assert Ok(sealed) = seal(vault.Person("ada"))
  let open = vault.open(catalog_support.vault(), _)
  assert open(sealed) == Ok("k")
  assert open(Sealed(..sealed, owner: vault.Person("bob")))
    == Error(vault.NotOpened)
  assert open(Sealed(..sealed, owner: vault.Everybody))
    == Error(vault.NotOpened)
}

/// Else everybody would think that this key is used.
pub fn a_server_with_personal_keys_gets_no_shared_one_test() -> Nil {
  let crm = catalog_support.personal(catalog_support.crm)
  assert catalog_support.store_of([#("crm", crm)])
    |> keep_with("team/sales", "crm", "x-key", "k")
    == #(Error(mcp_hub.PersonalKeys), Error(NothingKept))
}

pub fn what_could_change_the_request_is_no_key_test() -> Nil {
  let refused = fn(header, value) { keep("crm", header, value) }
  let bad_header = #(Error(mcp_hub.BadHeader), Error(NothingKept))
  assert refused("", "k") == bad_header
  assert refused("x key", "k") == bad_header
  assert refused("host", "k") == bad_header
  assert refused(string.repeat("x", 65), "k") == bad_header
  assert refused("content-length", "k") == bad_header
  assert refused("Mcp-Method", "k") == bad_header
  assert refused("X-Kumonren-Key", "k") == bad_header
  let bad_key = #(Error(mcp_hub.BadKey), Error(NothingKept))
  assert refused("x-key", "") == bad_key
  assert refused("x-key", "a\r\nhost: evil") == bad_key
  assert refused("x-key", "key\n") == bad_key
  assert refused("x-key", " key") == bad_key
  assert refused("x-key", "ключ") == bad_key
  assert refused("x-key", string.repeat("k", 8193)) == bad_key
}

pub fn a_header_of_the_transport_carries_no_key_test() -> Nil {
  use header <- list.each([
    "connection", "keep-alive", "proxy-connection", "transfer-encoding", "te",
    "upgrade", "trailer", "expect", "range", "via", "forwarded", "origin",
    "accept", "accept-encoding", "user-agent", "cookie", "last-event-id",
    "traceparent", "tracestate", "baggage",
  ])
  assert #(header, keep("crm", header, "k"))
    == #(header, #(Error(mcp_hub.BadHeader), Error(NothingKept)))
}

pub fn only_a_server_with_a_text_gets_a_key_test() -> Nil {
  let absent = #(Error(mcp_hub.NoSuchServer), Error(NothingKept))
  assert keep("nobody", "x-key", "k") == absent
  assert keep("empty", "x-key", "k") == absent
  // A team cannot change the key of another one.
  assert keep_in("team/other", "crm", "x-key", "k") == absent
  assert keep("broken", "x-key", "k") == absent
}

pub fn a_server_with_sessions_gets_a_key_too_test() -> Nil {
  let assert #(Ok("http://mail:8080/mcp"), Ok(#(sealed, "ada"))) =
    keep("mail", "x-key", "k")
  assert vault.open(catalog_support.vault(), sealed) == Ok("k")
}

pub fn nothing_prints_the_vault_test() -> Nil {
  let assert Ok(other) = vault.vault("another secret of the vault, 32 bytes")
  assert !string.contains(string.inspect(catalog_support.vault()), "<<")
  assert !string.contains(string.inspect(other), "<<")
}

pub fn a_short_secret_opens_no_vault_test() -> Nil {
  assert vault.vault("short") == Error(vault.SecretTooShort)
}

/// The one thing that everybody shares there, and it is for the provider.
pub fn the_secret_of_our_client_is_kept_for_the_token_endpoint_test() -> Nil {
  let crm = catalog_support.personal(catalog_support.crm)
  let assert #(Ok("https://login.example/token"), Ok(#(sealed, "ada"))) =
    catalog_support.store_of([#("crm", crm)])
    |> keep_with("team/sales", "crm", "client_secret", "shh")
  assert sealed.owner == vault.Everybody
  assert sealed.url == "https://login.example/token"
  assert vault.open(catalog_support.vault(), sealed) == Ok("shh")
}
