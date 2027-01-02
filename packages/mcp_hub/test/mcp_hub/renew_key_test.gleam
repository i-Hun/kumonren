//// The next key of a person, from the provider, before the last one is too old.

import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/option.{type Option, None, Some}
import mcp_hub
import mcp_hub/catalog_support
import mcp_hub/ports
import mcp_hub/sign_in
import mcp_hub/vault.{type Sealed}

const url = "https://crm.example/mcp"

const next =
  "{\"access_token\":\"at-2\",\"token_type\":\"Bearer\",\"refresh_token\":\"rt-2\",\"expires_in\":7200}"

type Happened {
  AskedFor(String, List(#(String, String)))
  Renewed(sign_in.Grant, Option(Int))
  Dropped
  Paused
  Expired(BitArray)
}

fn sealed(grant: sign_in.Grant) -> Sealed {
  let assert Ok(sealed) =
    vault.seal(
      catalog_support.vault(),
      "crm",
      vault.Person("ada"),
      vault.personal_header,
      url,
      sign_in.grant_to_text(grant),
    )
  sealed
}

/// The key of `ada` with this refresh token and age. The provider gives `given`.
fn keys(
  log: Subject(Happened),
  refresh: Option(String),
  age: ports.Age,
  given: Result(String, ports.ProviderError),
) -> mcp_hub.Keys {
  let last = sealed(catalog_support.grant("at-1", refresh))
  ports.Keys(
    ..catalog_support.keys(url),
    find: fn(_, _) { Ok(Some(last)) },
    age: fn(_) { Ok(age) },
    ask: fn(address, fields) {
      process.send(log, AskedFor(address, fields))
      given
    },
    pause: fn() { process.send(log, Paused) },
    renew: fn(old, new: Sealed, seconds) {
      assert old == last
      assert new.url == url
      let assert Ok(text) = vault.open(catalog_support.vault(), new)
      let assert Ok(grant) = sign_in.grant_from_text(text)
      process.send(log, Renewed(grant, seconds))
      Ok(True)
    },
    drop: fn(old) {
      assert old == last
      process.send(log, Dropped)
      Ok(Nil)
    },
  )
}

fn ask(
  keys: mcp_hub.Keys,
) -> Result(Option(#(String, String)), mcp_hub.CatalogRefusal) {
  let store =
    catalog_support.store_of([
      #("crm", catalog_support.personal(catalog_support.crm)),
    ])
  let assert Ok(tool) =
    mcp_hub.describe_tool(
      store,
      catalog_support.everything,
      "crm/find_customer",
    )
  mcp_hub.key_for_gateway(keys, tool, person: "ada")
}

fn all(log: Subject(Happened)) -> List(Happened) {
  case process.receive(log, 0) {
    Ok(one) -> [one, ..all(log)]
    Error(Nil) -> []
  }
}

const question = [
  #("grant_type", "refresh_token"),
  #("refresh_token", "rt-1"),
  #("client_id", "kumonren"),
  #("resource", url),
]

pub fn an_old_key_is_renewed_before_the_call_test() -> Nil {
  let log = process.new_subject()
  assert ask(keys(log, Some("rt-1"), ports.Old, Ok(next))) == Ok(None)
  assert all(log)
    == [
      AskedFor("https://login.example/token", question),
      Renewed(catalog_support.grant("at-2", Some("rt-2")), Some(7200)),
    ]
  // A provider may let the refresh token be used again.
  let same = "{\"access_token\":\"at-2\",\"token_type\":\"Bearer\"}"
  assert ask(keys(log, Some("rt-1"), ports.Old, Ok(same))) == Ok(None)
  let assert [_, Renewed(grant, None)] = all(log)
  assert grant == catalog_support.grant("at-2", Some("rt-1"))
}

pub fn a_key_is_renewed_with_the_secret_of_our_client_test() -> Nil {
  let log = process.new_subject()
  let without = keys(log, Some("rt-1"), ports.Old, Ok(next))
  let assert Ok(secret) =
    vault.seal(
      catalog_support.vault(),
      "crm",
      vault.Everybody,
      vault.client_secret_header,
      "https://login.example/token",
      "shh",
    )
  let with =
    ports.Keys(..without, find: fn(server, owner) {
      case owner {
        vault.Everybody -> Ok(Some(secret))
        vault.Person(_) -> without.find(server, owner)
      }
    })
  assert ask(with) == Ok(None)
  let assert [AskedFor(_, fields), ..] = all(log)
  assert list.key_find(fields, "client_secret") == Ok("shh")
}

pub fn a_fresh_key_asks_nobody_test() -> Nil {
  let log = process.new_subject()
  assert ask(keys(log, Some("rt-1"), ports.Fresh, Ok(next))) == Ok(None)
  assert all(log) == []
}

pub fn a_key_that_the_provider_took_back_is_gone_test() -> Nil {
  let log = process.new_subject()
  let missing = Error(mcp_hub.NotConnected("crm"))
  let over = Error(ports.GrantOver)
  assert ask(keys(log, Some("rt-1"), ports.Old, over)) == missing
  assert all(log)
    == [AskedFor("https://login.example/token", question), Dropped]
  // Without a refresh token there is nothing to ask with.
  assert ask(keys(log, None, ports.Old, Ok(next))) == missing
  assert all(log) == [Dropped]
}

/// Nobody has to connect again because a provider was away.
pub fn a_silent_provider_takes_no_key_away_test() -> Nil {
  let log = process.new_subject()
  let silent = Error(ports.ProviderSilent)
  assert ask(keys(log, Some("rt-1"), ports.Old, silent))
    == Error(mcp_hub.CatalogUnavailable)
  let broken = Error(ports.ProviderBroken("status 401 invalid_client"))
  assert ask(keys(log, Some("rt-1"), ports.Old, broken))
    == Error(mcp_hub.CatalogBroken(
      "the key of server crm got no next one: status 401 invalid_client",
    ))
  assert !list.contains(all(log), Dropped)
}

pub fn a_second_call_waits_for_the_first_test() -> Nil {
  let log = process.new_subject()
  assert ask(keys(log, Some("rt-1"), ports.Asked, Ok(next)))
    == Error(mcp_hub.CatalogUnavailable)
  let seen = all(log)
  assert list.length(seen) == 25
  assert list.all(seen, fn(one) { one == Paused })
}

/// Else the key that a person took back would be there again.
pub fn a_key_that_changed_meanwhile_is_read_again_test() -> Nil {
  let log = process.new_subject()
  let gone = process.new_subject()
  let before = keys(log, Some("rt-1"), ports.Old, Ok(next))
  let keys =
    ports.Keys(
      ..before,
      find: fn(server, owner) {
        case process.receive(gone, 0) {
          Ok(Nil) -> Ok(None)
          Error(Nil) -> before.find(server, owner)
        }
      },
      renew: fn(_, _, _) {
        process.send(gone, Nil)
        Ok(False)
      },
    )
  assert ask(keys) == Error(mcp_hub.NotConnected("crm"))
}

/// The gateway greets this one with the key, so the new one goes out with the call.
pub fn an_older_server_gets_the_new_key_test() -> Nil {
  let place = "http://mail:8080/mcp"
  let kept = process.new_subject()
  let seal = fn(access) {
    let assert Ok(sealed) =
      catalog_support.grant(access, Some("rt-1"))
      |> sign_in.grant_to_text
      |> vault.seal(
        catalog_support.vault(),
        "mail",
        vault.Person("ada"),
        vault.personal_header,
        place,
        _,
      )
    sealed
  }
  let keys =
    ports.Keys(
      ..catalog_support.keys(place),
      find: fn(_, _) {
        case process.receive(kept, 0) {
          Ok(new) -> Ok(Some(new))
          Error(Nil) -> Ok(Some(seal("at-1")))
        }
      },
      age: fn(_) { Ok(ports.Old) },
      ask: fn(_, _) { Ok(next) },
      renew: fn(_, new, _) {
        process.send(kept, new)
        Ok(True)
      },
    )
  let store =
    catalog_support.store_of([
      #("mail", catalog_support.personal(catalog_support.mail)),
    ])
  let assert Ok(tool) =
    mcp_hub.describe_tool(store, catalog_support.everything, "mail/send")
  assert mcp_hub.key_for_gateway(keys, tool, person: "ada")
    == Ok(Some(#("x-kumonren-key", "080de6913e258669 Bearer at-2")))
}

pub fn only_the_key_that_was_sent_is_renewed_after_a_refusal_test() -> Nil {
  let log = process.new_subject()
  let refused_after_a_replacement = fn(refresh) {
    let sent = sealed(catalog_support.grant("at-1", refresh))
    let stock = process.new_subject()
    process.send(stock, sent)
    process.send(stock, sealed(catalog_support.grant("at-2", refresh)))
    let keys =
      ports.Keys(
        ..keys(log, refresh, ports.Fresh, Ok(next)),
        find: fn(_, _) {
          let assert Ok(key) = process.receive(stock, 0)
          Ok(Some(key))
        },
        expire: fn(key: Sealed) {
          process.send(log, Expired(key.bytes))
          Ok(Nil)
        },
      )
    let store =
      catalog_support.store_of([
        #("crm", catalog_support.personal(catalog_support.crm)),
      ])
    let assert Ok(tool) =
      mcp_hub.describe_tool(
        store,
        catalog_support.everything,
        "crm/find_customer",
      )
    let refused = mcp_hub.watch_key(keys, tool.server, tool.about, "ada")
    // Another call puts a new key in its place before the answer is back.
    let assert Ok(_) = process.receive(stock, 0)
    #(refused(), sent.bytes)
  }
  let #(outcome, sent) = refused_after_a_replacement(Some("rt-1"))
  assert outcome == Ok(Nil)
  assert all(log) == [Expired(sent)]
  // One that nothing renews stays, for the person to replace.
  assert refused_after_a_replacement(None).0 == Ok(Nil)
  assert all(log) == []
}
