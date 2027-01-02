//// A new secret for the vault, on a real PostgreSQL.

import envoy
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import mcp_hub
import mcp_hub/catalog.{Entry, Everybody}
import mcp_hub/catalog_support
import mcp_hub/decide_call/handler as decide
import mcp_hub/ports
import mcp_hub/reseal_keys/postgres
import mcp_hub/rotation
import mcp_hub/sign_in
import mcp_hub/support
import mcp_hub/vault
import mcp_vault
import pog
import storage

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

/// Prepare a real stateless call, then change the row before the gateway
/// decides and before the refusal comes back.
fn in_flight(
  same_grant: Bool,
  change: fn(mcp_hub.Keys, vault.Sealed) -> Nil,
) -> Nil {
  use database <- support.with_database
  let #(_, secret) = secret()
  let keys = mcp_hub.keys(database, secret, mcp_hub.ask_provider)
  let server = publish(database, catalog_support.personal(catalog_support.crm))
  let grant = catalog_support.grant("access", Some("refresh"))
  let owner = vault.Person("ada")
  let sealed = keep(keys, server, owner, sign_in.grant_to_text(grant), None)
  let catalog = mcp_hub.catalog(database)
  let scopes = ["installation"]
  let assert Ok(tool) =
    mcp_hub.describe_tool(catalog, scopes, server <> "/find_customer")
  let assert Ok(call) = mcp_hub.key_for_call(keys, tool, person: "ada")
  let assert Some(#(field, value)) = call.meta
  let params =
    json.object([
      #("name", json.string("find_customer")),
      #("_meta", json.object([#(field, json.string(value))])),
    ])
    |> json.to_string
  let calls =
    ports.Calls(
      caller: fn(_) { Ok(#("ada", scopes, None)) },
      catalog:,
      keys:,
      approve: fn(_, _, _, _, _) { Ok(ports.Approved) },
    )
  let command =
    decide.Command([server], "tools/call", params, "token", [
      #(server, tool.place),
    ])
  change(keys, sealed)
  let decision = decide.handle(calls, command)
  assert call.refused() == Ok(Nil)
  let current = stored(keys, server, owner)
  case same_grant {
    True -> {
      assert current.bytes != sealed.bytes
      assert keys.age(current) == Ok(ports.Old)
      assert decision == Ok(Some(#("authorization", "Bearer access")))
    }
    False -> {
      assert keys.age(current) == Ok(ports.Fresh)
      assert decision == Error(decide.KeyReplaced)
    }
  }
}

pub fn resealing_preserves_the_grant_of_a_call_test() -> Nil {
  use keys, sealed <- in_flight(True)
  let entry = Entry(sealed.server, "installation", Everybody)
  let assert Ok(text) = vault.open(keys.vault, sealed)
  let assert Ok(next) =
    vault.seal(
      keys.vault,
      sealed.server,
      sealed.owner,
      sealed.header,
      url,
      text,
    )
  assert postgres.replace(keys.database, postgres.Stored(sealed, entry), next)
    == Ok(True)
}

pub fn renewal_replaces_the_grant_even_with_identical_bytes_test() -> Nil {
  use keys, sealed <- in_flight(False)
  assert keys.renew(sealed, sealed, None) == Ok(True)
}

pub fn reconnect_replaces_the_grant_even_with_identical_bytes_test() -> Nil {
  use keys, sealed <- in_flight(False)
  let entry = Entry(sealed.server, "installation", Everybody)
  assert keys.keep(sealed, None, entry, catalog_support.personal_key(), "ada")
    == Ok(ports.KeyKept)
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
  let assert Ok(both) = mcp_vault.accept_previous_secret(new, old_text)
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
  let current = keep(during, other, vault.Everybody, "three", None)

  let assert Ok(report) = rotation.reseal(database, both, fn(token) { token })
  assert report.resealed == 2
  assert left(report, [shared, personal, other]) == []
  // The previous secret is gone, and every key opens.
  assert vault.open(new, stored(during, shared, vault.Everybody)) == Ok("one")
  assert vault.open(new, stored(during, personal, ada)) == Ok("two")
  assert vault.open(new, stored(during, other, vault.Everybody)) == Ok("three")
  assert stored(during, other, vault.Everybody) == current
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
  let assert Ok(both) = mcp_vault.accept_previous_secret(new, old_text)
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
      postgres.Stored(
        read,
        Entry(name: server, scope: "installation", audience: Everybody),
      )
    assert postgres.replace(database, stale, read) == Ok(False)
    assert stored(keys, server, owner) == given
  })
}

pub fn the_tokens_of_a_sign_in_are_sealed_again_too_test() -> Nil {
  use _, database <- support.with_store
  let #(old_text, old) = secret()
  let #(_, new) = secret()
  let assert Ok(both) = mcp_vault.accept_previous_secret(new, old_text)
  let server = publish(database, catalog_support.personal(catalog_support.crm))
  let owner = vault.Person(support.fresh_name())
  let keys = mcp_hub.keys(database, old, mcp_hub.ask_provider)
  let grant =
    sign_in.Grant(
      access: "access",
      refresh: Some("refresh"),
      token_endpoint: "https://hub.example/token",
      client_id: "hub",
    )
  keep(keys, server, owner, sign_in.grant_to_text(grant), None)

  let assert Ok(report) =
    rotation.reseal(database, both, fn(token) { "new " <> token })
  assert report.resealed == 1
  assert left(report, [server]) == []
  let assert Ok(text) = vault.open(new, stored(keys, server, owner))
  assert sign_in.grant_from_text(text)
    == Ok(
      sign_in.Grant(..grant, access: "new access", refresh: Some("new refresh")),
    )
}

pub fn the_final_read_finds_an_old_key_written_during_reseal_test() -> Nil {
  use _, database <- support.with_store
  let #(old_text, old) = secret()
  let #(_, new) = secret()
  let assert Ok(both) = mcp_vault.accept_previous_secret(new, old_text)
  let signing_in =
    publish(database, catalog_support.personal(catalog_support.crm))
  let arriving = publish(database, catalog_support.crm)
  let before = mcp_hub.keys(database, old, mcp_hub.ask_provider)
  let grant =
    sign_in.Grant(
      access: "access",
      refresh: None,
      token_endpoint: "https://hub.example/token",
      client_id: "hub",
    )
  keep(
    before,
    signing_in,
    vault.Person(support.fresh_name()),
    sign_in.grant_to_text(grant),
    None,
  )

  let assert Ok(report) =
    mcp_vault.reseal_keys(database, both, fn(token) {
      // The initial scan has returned, but the final read has not happened.
      keep(before, arriving, vault.Everybody, "arrived", None)
      token
    })
  assert string.contains(report, "Sealed again: 1.")
  assert string.contains(report, arriving <> ": in use, run again")
}

pub fn a_new_secret_of_the_hub_seals_the_place_again_test() -> Nil {
  use _, database <- support.with_store
  let #(old_text, old) = secret()
  let #(_, new) = secret()
  // The run does not ask the secret store: this vault has none.
  let assert Ok(both) = mcp_vault.accept_previous_secret(new, old_text)
  let server = publish(database, catalog_support.crm)
  let keys = mcp_hub.keys(database, old, mcp_hub.ask_provider)
  let reference = vault.stored_at("secret/data/mail#token")
  keep(keys, server, vault.Everybody, reference, None)

  let assert Ok(report) = rotation.reseal(database, both, fn(token) { token })
  assert report.resealed == 1
  assert vault.open(new, stored(keys, server, vault.Everybody)) == Ok(reference)
}

fn with_one_connection(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) =
    storage.fail_fast_pool(process.new_name("reseal_pool"), url, 1)
  let assert Ok(started) = pog.start(config)
  run(started.data)
  process.send_exit(started.pid)
}

pub fn being_unable_to_read_stops_the_run_test() -> Nil {
  use database <- with_one_connection
  let #(_, vault) = secret()
  let assert Ok(refused) =
    pog.transaction(database, fn(_) {
      Ok(rotation.reseal(database, vault, fn(token) { token }))
    })
  assert refused == Error(rotation.Stopped("the database does not answer"))
}

/// Holds the only connection until the returned function releases it.
fn hold(database: pog.Connection) -> fn() -> Nil {
  let held = process.new_subject()
  let ended = process.new_subject()
  process.spawn(fn() {
    let outcome =
      pog.transaction(database, fn(_) {
        let release = process.new_subject()
        process.send(held, release)
        let assert Ok(Nil) = process.receive(release, within: 2000)
        Ok(Nil)
      })
    process.send(ended, outcome)
  })
  let assert Ok(release) = process.receive(held, within: 2000)
  fn() {
    process.send(release, Nil)
    assert process.receive(ended, within: 2000) == Ok(Ok(Nil))
  }
}

pub fn being_unable_to_write_stops_the_run_test() -> Nil {
  use database <- with_one_connection
  let #(old_text, old) = secret()
  let #(_, new) = secret()
  let assert Ok(both) = mcp_vault.accept_previous_secret(new, old_text)
  let server = publish(database, catalog_support.personal(catalog_support.crm))
  let owner = vault.Person(support.fresh_name())
  let keys = mcp_hub.keys(database, old, mcp_hub.ask_provider)
  let grant =
    sign_in.Grant(
      access: "access",
      refresh: None,
      token_endpoint: "https://hub.example/token",
      client_id: "hub",
    )
  let saved = keep(keys, server, owner, sign_in.grant_to_text(grant), None)

  let held = process.new_subject()
  let refused =
    rotation.reseal(database, both, fn(token) {
      // The scan has found the grant, but the replacement cannot get a connection.
      process.send(held, hold(database))
      token
    })
  let assert Ok(release) = process.receive(held, within: 0)
  release()
  assert refused == Error(rotation.Stopped("the database does not answer"))
  assert stored(keys, server, owner) == saved
}
