//// A new secret for the vault, with a fake store.

import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import mcp_hub/catalog.{Entry, Everybody}
import mcp_hub/ports
import mcp_hub/reseal_keys/handler.{Left, Report, Stored}
import mcp_hub/sign_in
import mcp_hub/vault

fn vault_of(letter: String) -> vault.Vault {
  let assert Ok(vault) = vault.vault(string.repeat(letter, 32))
  vault
}

fn under(vault: vault.Vault, server: String) -> handler.Stored {
  let assert Ok(sealed) =
    vault.seal(
      vault,
      server,
      vault.Everybody,
      vault.personal_header,
      "https://crm.example/mcp",
      "value",
    )
  Stored(
    sealed,
    Entry(name: server, scope: "installation", audience: Everybody),
  )
}

fn store(
  found: List(handler.Stored),
  replace: Result(Bool, ports.StoreError),
) -> handler.Store {
  handler.Store(all: fn() { Ok(found) }, replace: fn(_, _) { replace })
}

fn same(token: String) -> String {
  token
}

fn both() -> vault.Vault {
  let assert Ok(both) = vault.accepting(vault_of("n"), string.repeat("o", 32))
  both
}

pub fn a_key_that_is_current_is_left_alone_test() -> Nil {
  let found = [under(vault_of("n"), "crm")]
  let fails = store(found, Error(ports.StoreUnavailable))
  assert handler.handle(fails, both(), same)
    == Ok(Report(resealed: 0, left: []))
}

pub fn a_key_that_changed_under_the_run_is_left_for_the_next_test() -> Nil {
  let found = [under(vault_of("o"), "crm"), under(vault_of("x"), "erp")]
  let assert Ok(report) = handler.handle(store(found, Ok(False)), both(), same)
  assert report.resealed == 0
  assert list.contains(report.left, Left("crm", None, True))
  assert list.contains(report.left, Left("erp", None, False))
}

pub fn a_replaced_key_is_counted_test() -> Nil {
  let found = [under(vault_of("o"), "crm")]
  let assert Ok(report) = handler.handle(store(found, Ok(True)), both(), same)
  assert report.resealed == 1
  // The fake keeps what it had, so the second read still finds it.
  assert report.left == [Left("crm", None, True)]
}

pub fn a_store_that_fails_stops_the_run_test() -> Nil {
  let failed = Error(handler.Failed(ports.StoreUnavailable))
  let unread =
    handler.Store(
      all: fn() { Error(ports.StoreUnavailable) },
      replace: fn(_, _) { Ok(True) },
    )
  assert handler.handle(unread, both(), same) == failed
  let found = [under(vault_of("o"), "crm")]
  let unwritten = store(found, Error(ports.StoreUnavailable))
  assert handler.handle(unwritten, both(), same) == failed
}

pub fn the_tokens_of_a_sign_in_are_sealed_again_too_test() -> Nil {
  let grant =
    sign_in.Grant(
      access: "access",
      refresh: Some("refresh"),
      token_endpoint: "https://hub.example/token",
      client_id: "hub",
    )
  let assert Ok(sealed) =
    vault.seal(
      vault_of("o"),
      "airflow",
      vault.Person("ada"),
      vault.personal_header,
      "https://hub.example/mcp",
      sign_in.grant_to_text(grant),
    )
  let found = [
    Stored(
      sealed,
      Entry(name: "airflow", scope: "installation", audience: Everybody),
    ),
  ]
  let written = process.new_subject()
  let keeping =
    handler.Store(all: fn() { Ok(found) }, replace: fn(_, next) {
      process.send(written, next)
      Ok(True)
    })
  let assert Ok(_) =
    handler.handle(keeping, both(), fn(token) { "new " <> token })
  let assert Ok(next) = process.receive(written, 0)
  let assert Ok(text) = vault.open(vault_of("n"), next)
  assert sign_in.grant_from_text(text)
    == Ok(
      sign_in.Grant(..grant, access: "new access", refresh: Some("new refresh")),
    )
}
