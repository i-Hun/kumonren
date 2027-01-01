//// The keys of servers on a real PostgreSQL.

import audit
import gleam/dict
import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import mcp_hub
import mcp_hub/catalog.{Entry, Everybody}
import mcp_hub/catalog_support
import mcp_hub/ports
import mcp_hub/support
import mcp_hub/vault
import mcp_preview

pub fn a_new_key_takes_the_place_of_the_last_test() -> Nil {
  use _, database <- support.with_store
  let catalog = mcp_hub.catalog(database)
  let assert Ok(secret) = mcp_hub.vault(string.repeat("s", 32))
  let keys = mcp_hub.keys(database, secret, mcp_hub.ask_provider)
  let server = support.fresh_name()
  let keep = fn(header, value) {
    mcp_hub.keep_server_key(
      catalog,
      keys,
      scope: "installation",
      server:,
      header:,
      value:,
      person: "ada",
    )
  }
  assert keep("x-key", "one") == Error(mcp_hub.NoSuchServer)
  let assert Ok(_) =
    mcp_hub.publish_server(
      catalog,
      "installation",
      server,
      catalog_support.crm,
      person: "ada",
    )
  assert keys.find(server, vault.Everybody) == Ok(None)
  assert keep("x-key", "one") == Ok("https://crm.example/mcp")
  assert keep("authorization", "two") == Ok("https://crm.example/mcp")
  let assert Ok(Some(sealed)) = keys.find(server, vault.Everybody)
  assert sealed.header == "authorization"
  assert vault.open(keys.vault, sealed) == Ok("two")
  // The server moves, and gets its key again for the new address.
  let moved = string.replace(catalog_support.crm, "crm.example", "new.example")
  let assert Ok(_) =
    mcp_hub.publish_server(catalog, "installation", server, moved, "ada")
  let assert Ok(Some(sealed)) = keys.find(server, vault.Everybody)
  assert sealed.url == "https://crm.example/mcp"
  assert keep("x-key", "three") == Ok("https://new.example/mcp")
  let assert Ok(Some(sealed)) = keys.find(server, vault.Everybody)
  assert sealed.url == "https://new.example/mcp"
  assert vault.open(keys.vault, sealed) == Ok("three")
  let forget = mcp_hub.forget_server_key(keys, scope: _, server:, person: "bob")
  assert forget("team/other") == Ok(ports.NoKey)
  assert forget("installation") == Ok(mcp_hub.key_forgotten)
  assert forget("installation") == Ok(ports.NoKey)
  assert keys.find(server, vault.Everybody) == Ok(None)
  // The log names who and which server, and nothing else.
  let assert Ok(actions) = audit.actions(database, after: 0, limit: 100_000)
  let mine =
    list.filter_map(actions, fn(recorded) {
      let audit.Action(actor:, name:, facts:, ..) = recorded.action
      case
        dict.get(facts, "server") == Ok(audit.Code(server))
        && string.starts_with(name, "mcp.")
      {
        True -> Ok(#(actor, name, dict.size(facts)))
        False -> Error(Nil)
      }
    })
  let ada = audit.Person("ada")
  assert mine
    == [
      #(ada, "mcp.key_kept", 1),
      #(ada, "mcp.key_kept", 1),
      #(ada, "mcp.key_kept", 1),
      #(audit.Person("bob"), "mcp.key_forgotten", 1),
    ]
}

pub fn each_person_has_a_key_of_their_own_test() -> Nil {
  use _, database <- support.with_store
  let catalog = mcp_hub.catalog(database)
  let assert Ok(secret) = mcp_hub.vault(string.repeat("s", 32))
  let keys = mcp_hub.keys(database, secret, mcp_hub.ask_provider)
  let name = support.fresh_name()
  let ada = support.fresh_name()
  let bob = support.fresh_name()
  let assert Ok(_) =
    catalog_support.personal(catalog_support.crm)
    |> mcp_hub.publish_server(catalog, "installation", name, _, person: ada)
  let url = "https://crm.example/mcp"
  let expected = catalog_support.personal_key()
  let keep = fn(person, value) {
    let owner = vault.Person(person)
    let assert Ok(sealed) =
      vault.seal(secret, name, owner, vault.personal_header, url, value)
    keys.keep(
      sealed,
      None,
      Entry(name:, scope: "installation", audience: Everybody),
      expected,
      person,
    )
  }
  let value = fn(person) {
    use sealed <- result.map(keys.find(name, vault.Person(person)))
    use sealed <- option.map(sealed)
    vault.open(secret, sealed)
  }
  assert keep(ada, "one") == Ok(ports.KeyKept)
  assert keep(ada, "two") == Ok(ports.KeyKept)
  assert keep(bob, "three") == Ok(ports.KeyKept)
  assert value(ada) == Ok(Some(Ok("two")))
  assert value(bob) == Ok(Some(Ok("three")))
  assert keys.find(name, vault.Everybody) == Ok(None)
  assert keys.connected(ada) == Ok([#(name, url)])
  let assert Ok(known) = mcp_preview.knowing(keys, [bob, "nobody"])
  assert keys.left(bob) == Ok([])
  assert mcp_hub.disconnect_person_key(database, name, bob) == Ok(True)
  assert mcp_hub.disconnect_person_key(database, name, bob) == Ok(False)
  assert value(bob) == Ok(None)
  // What was read at once stays, and nobody else is missing from it.
  assert known.connected(bob) == Ok([#(name, url)])
  assert known.connected("nobody") == Ok([])
  assert known.connected(ada) == Ok([#(name, url)])
  assert keys.left(bob) == Ok([name])
  assert keys.left(ada) == Ok([])
  assert value(ada) == Ok(Some(Ok("two")))
  // Whoever was shut out leaves no key behind.
  assert mcp_hub.forget_person_keys(database, ada) == Ok(Nil)
  assert keys.connected(ada) == Ok([])
  assert keep(bob, "four") == Ok(ports.KeyKept)
  assert keys.left(bob) == Ok([])
  let assert Ok(many) = mcp_hub.forget_all_person_keys(database)
  assert many >= 1
  assert keys.connected(bob) == Ok([])
}

/// A new key and a disconnect at the same moment: one of them comes last, and there
/// is never a key of a server that the person left.
pub fn a_key_and_a_disconnect_wait_for_each_other_test() -> Nil {
  use _, database <- support.with_store
  let catalog = mcp_hub.catalog(database)
  let secret = catalog_support.vault()
  let keys = mcp_hub.keys(database, secret, mcp_hub.ask_provider)
  let name = support.fresh_name()
  let assert Ok(_) =
    catalog_support.personal(catalog_support.crm)
    |> mcp_hub.publish_server(catalog, "installation", name, _, person: "ada")
  let url = "https://crm.example/mcp"
  let expected = catalog_support.personal_key()
  use _ <- list.each(list.repeat(Nil, 40))
  let person = support.fresh_name()
  let owner = vault.Person(person)
  let assert Ok(sealed) =
    vault.seal(secret, name, owner, vault.personal_header, url, "one")
  let entry = Entry(name:, scope: "installation", audience: Everybody)
  let done = process.new_subject()
  process.spawn(fn() {
    process.send(done, keys.keep(sealed, None, entry, expected, person))
  })
  process.spawn(fn() {
    let ended = mcp_hub.disconnect_person_key(database, name, person)
    process.send(
      done,
      ended
        |> result.replace(ports.KeyKept)
        |> result.replace_error(ports.StoreUnavailable),
    )
  })
  assert process.receive(done, 5000) == Ok(Ok(ports.KeyKept))
  assert process.receive(done, 5000) == Ok(Ok(ports.KeyKept))
  let assert Ok(connected) = keys.connected(person)
  let assert Ok(left) = keys.left(person)
  assert list.is_empty(connected) != list.is_empty(left)
}

/// Of all calls at one moment only one asks the provider for the next key.
pub fn one_call_renews_a_key_that_gets_old_test() -> Nil {
  use _, database <- support.with_store
  let assert Ok(secret) = mcp_hub.vault(string.repeat("s", 32))
  let keys = mcp_hub.keys(database, secret, mcp_hub.ask_provider)
  let name = support.fresh_name()
  let ada = support.fresh_name()
  let assert Ok(_) =
    catalog_support.personal(catalog_support.crm)
    |> mcp_hub.publish_server(
      mcp_hub.catalog(database),
      "installation",
      name,
      _,
      person: ada,
    )
  let seal = fn(value) {
    let url = "https://crm.example/mcp"
    let assert Ok(sealed) =
      vault.Person(ada)
      |> vault.seal(secret, name, _, vault.personal_header, url, value)
    sealed
  }
  let expected = catalog_support.personal_key()
  let keep = fn(sealed, seconds) {
    keys.keep(
      sealed,
      seconds,
      Entry(name:, scope: "installation", audience: Everybody),
      expected,
      ada,
    )
  }
  let one = seal("one")
  assert keep(one, None) == Ok(ports.KeyKept)
  assert keys.age(one) == Ok(ports.Fresh)
  assert keep(one, Some(3600)) == Ok(ports.KeyKept)
  assert keys.age(one) == Ok(ports.Fresh)
  assert keep(one, Some(60)) == Ok(ports.KeyKept)
  assert keys.age(one) == Ok(ports.Old)
  assert keys.age(one) == Ok(ports.Asked)
  let two = seal("two")
  assert keys.age(two) == Ok(ports.Replaced)
  assert keys.renew(two, one, None) == Ok(False)
  assert keys.renew(one, two, Some(60)) == Ok(True)
  // The next one is old at once here, and its turn is free again.
  assert keys.age(two) == Ok(ports.Old)
  assert keys.renew(one, two, None) == Ok(False)
  // Only this key goes, not one that came in its place.
  assert keys.drop(one) == Ok(Nil)
  assert keys.age(two) == Ok(ports.Asked)
  assert keys.drop(two) == Ok(Nil)
  assert keys.find(name, vault.Person(ada)) == Ok(None)
}
