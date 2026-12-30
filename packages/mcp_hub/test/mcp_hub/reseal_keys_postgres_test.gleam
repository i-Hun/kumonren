//// A new secret for the vault, on a real PostgreSQL.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import mcp_hub
import mcp_hub/catalog.{Entry, Everybody}
import mcp_hub/catalog_support
import mcp_hub/ports
import mcp_hub/reseal_keys/handler
import mcp_hub/reseal_keys/postgres
import mcp_hub/rotation
import mcp_hub/support
import mcp_hub/vault
import pog

const url = "https://crm.example/mcp"

/// Keys of earlier tests stay in the database, under other secrets. A secret of
/// its own keeps them out of what a run here seals again.
fn secret() -> #(String, mcp_hub.Vault) {
  let text = support.fresh_name() <> string.repeat("s", 32)
  let assert Ok(vault) = mcp_hub.vault(text)
  #(text, vault)
}

fn publish(database: pog.Connection, text: String) -> String {
  let name = support.fresh_name()
  let assert Ok(_) =
    mcp_hub.publish_server(
      mcp_hub.catalog(database),
      "installation",
      name,
      text,
      person: "ada",
    )
  name
}

fn keep(
  keys: mcp_hub.Keys,
  server: String,
  owner: vault.Owner,
  value: String,
  seconds: Option(Int),
) -> vault.Sealed {
  let assert Ok(sealed) =
    vault.seal(keys.vault, server, owner, vault.personal_header, url, value)
  let entry = Entry(name: server, scope: "installation", audience: Everybody)
  let expected = case owner {
    vault.Everybody -> catalog.Shared
    vault.Person(_) -> catalog_support.personal_key()
  }
  let assert Ok(ports.KeyKept) =
    keys.keep(sealed, seconds, entry, expected, "ada")
  sealed
}

fn stored(
  keys: mcp_hub.Keys,
  server: String,
  owner: vault.Owner,
) -> vault.Sealed {
  let assert Ok(Some(sealed)) = keys.find(server, owner)
  sealed
}

/// What is left of these servers: server, person, whether another run takes it.
fn left(
  report: rotation.Report,
  servers: List(String),
) -> List(#(String, Option(String), Bool)) {
  report.left
  |> list.filter(fn(left) { list.contains(servers, left.server) })
  |> list.map(fn(left) { #(left.server, left.owner, left.busy) })
}

pub fn a_run_seals_everything_again_and_may_be_repeated_test() -> Nil {
  use _, database <- support.with_store
  let #(old_text, old) = secret()
  let #(_, new) = secret()
  let assert Ok(both) = rotation.operations.accepting(new, old_text)
  let shared = publish(database, catalog_support.crm)
  let personal =
    publish(database, catalog_support.personal(catalog_support.crm))
  let ada = vault.Person(support.fresh_name())
  let before = mcp_hub.keys(database, old, mcp_hub.ask_provider)
  keep(before, shared, vault.Everybody, "one", None)
  keep(before, personal, ada, "two", None)
  // While both are accepted, a key of either secret opens.
  let during = mcp_hub.keys(database, both, mcp_hub.ask_provider)
  assert vault.open(both, stored(during, shared, vault.Everybody)) == Ok("one")
  // An interrupted run leaves some keys done: this one already is.
  let other = publish(database, catalog_support.crm)
  keep(during, other, vault.Everybody, "three", None)

  let assert Ok(report) = rotation.reseal(database, both, fn(token) { token })
  assert report.resealed == 2
  assert left(report, [shared, personal, other]) == []
  // The previous secret is gone, and every key opens.
  assert vault.open(new, stored(during, shared, vault.Everybody)) == Ok("one")
  assert vault.open(new, stored(during, personal, ada)) == Ok("two")
  assert vault.open(new, stored(during, other, vault.Everybody)) == Ok("three")
  assert vault.open(old, stored(during, shared, vault.Everybody))
    == Error(vault.NotOpened)
  let assert Ok(again) = rotation.reseal(database, both, fn(token) { token })
  assert again.resealed == 0
}

pub fn a_run_says_what_is_left_test() -> Nil {
  use _, database <- support.with_store
  let #(old_text, old) = secret()
  let #(_, new) = secret()
  let #(_, lost) = secret()
  let assert Ok(both) = rotation.operations.accepting(new, old_text)
  let server = publish(database, catalog_support.personal(catalog_support.crm))
  let busy = support.fresh_name()
  let gone = support.fresh_name()
  let before = mcp_hub.keys(database, old, mcp_hub.ask_provider)
  // A call is asking the provider for the next key of this person.
  let renewed = keep(before, server, vault.Person(busy), "one", Some(60))
  assert before.age(renewed) == Ok(ports.Old)
  mcp_hub.keys(database, lost, mcp_hub.ask_provider)
  |> keep(server, vault.Person(gone), "two", None)

  let assert Ok(report) = rotation.reseal(database, both, fn(token) { token })
  assert report.resealed == 0
  let found = left(report, [server])
  assert list.length(found) == 2
  assert list.contains(found, #(server, Some(busy), True))
  assert list.contains(found, #(server, Some(gone), False))
  // The call that was renewing still finds the key that it has read.
  assert before.renew(renewed, renewed, None) == Ok(True)
  let assert Ok(report) = rotation.reseal(database, both, fn(token) { token })
  assert report.resealed == 1
  assert left(report, [server]) == [#(server, Some(gone), False)]
}

/// A run reads a key and writes later. What was given in between stays.
pub fn a_key_replaced_during_a_run_stays_test() -> Nil {
  use _, database <- support.with_store
  let #(_, vault) = secret()
  let shared = publish(database, catalog_support.crm)
  let personal =
    publish(database, catalog_support.personal(catalog_support.crm))
  let ada = vault.Person(support.fresh_name())
  let keys = mcp_hub.keys(database, vault, mcp_hub.ask_provider)
  [#(shared, vault.Everybody), #(personal, ada)]
  |> list.each(fn(owned) {
    let #(server, owner) = owned
    let read = keep(keys, server, owner, "read", None)
    let given = keep(keys, server, owner, "given", None)
    let stale =
      handler.Stored(
        read,
        Entry(name: server, scope: "installation", audience: Everybody),
      )
    assert postgres.store(database).replace(stale, read) == Ok(False)
    assert stored(keys, server, owner) == given
  })
}
