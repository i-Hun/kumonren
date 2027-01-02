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
    find_grant: fn(_, _) { Ok(Some(#(last, <<1>>))) },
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
  let with = ports.Keys(..without, find: fn(_, _) { Ok(Some(secret)) })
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
      find_grant: fn(server, person) {
        case process.receive(gone, 0) {
          Ok(Nil) -> Ok(None)
          Error(Nil) -> before.find_grant(server, person)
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
      find_grant: fn(_, _) {
        case process.receive(kept, 0) {
          Ok(new) -> Ok(Some(#(new, <<2>>)))
          Error(Nil) -> Ok(Some(#(seal("at-1"), <<1>>)))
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

/// The key of `ada` for the older server, which goes out with the call itself.
fn mail_key(access: String, refresh: Option(String)) -> Sealed {
  let assert Ok(sealed) =
    catalog_support.grant(access, refresh)
    |> sign_in.grant_to_text
    |> vault.seal(
      catalog_support.vault(),
      "mail",
      vault.Person("ada"),
      vault.personal_header,
      "http://mail:8080/mcp",
      _,
    )
  sealed
}

fn mail_tool(server: String) -> mcp_hub.Tool {
  let store = catalog_support.store_of([#("mail", server)])
  let assert Ok(tool) =
    mcp_hub.describe_tool(store, catalog_support.everything, "mail/send")
  tool
}

/// Keys whose store gives these, one for each read, and then the last one again.
fn keys_in_turn(
  log: Subject(Happened),
  first: List(#(Sealed, BitArray)),
  last: #(Sealed, BitArray),
) -> mcp_hub.Keys {
  let stock = process.new_subject()
  list.each(first, process.send(stock, _))
  ports.Keys(
    ..catalog_support.keys("http://mail:8080/mcp"),
    find_grant: fn(_, _) {
      case process.receive(stock, 0) {
        Ok(key) -> Ok(Some(key))
        Error(Nil) -> Ok(Some(last))
      }
    },
    age: fn(_) { Ok(ports.Fresh) },
    expire: fn(_, _, version) {
      process.send(log, Expired(version))
      Ok(Nil)
    },
  )
}

/// A late refusal must not make old a key that was never sent.
pub fn only_a_key_no_newer_than_the_sent_one_is_made_old_test() -> Nil {
  let log = process.new_subject()
  let tool = mail_tool(catalog_support.personal(catalog_support.mail))
  let first = #(mail_key("at-1", Some("rt-1")), <<1>>)
  let second = #(mail_key("at-2", Some("rt-1")), <<2>>)
  let header = fn(access) {
    Some(#("x-kumonren-key", "080de6913e258669 Bearer " <> access))
  }
  let third = #(mail_key("at-3", Some("rt-1")), <<3>>)
  // Replaced after the read to renew: the next read gives both the header and
  // the key to watch.
  let keys = keys_in_turn(log, [first, second], third)
  let assert Ok(call) = mcp_hub.key_for_call(keys, tool, person: "ada")
  assert call.header == header("at-2")
  assert call.refused() == Ok(Nil)
  assert all(log) == [Expired(<<2>>)]
  // Replaced after that read.
  let keys = keys_in_turn(log, [first, first], second)
  let assert Ok(call) = mcp_hub.key_for_call(keys, tool, person: "ada")
  assert call.header == header("at-1")
  assert call.refused() == Ok(Nil)
  assert all(log) == [Expired(<<1>>)]
}

pub fn a_key_that_cannot_be_read_for_the_call_is_an_error_test() -> Nil {
  let tool = mail_tool(catalog_support.personal(catalog_support.mail))
  let key = #(mail_key("at-1", Some("rt-1")), <<1>>)
  let stock = process.new_subject()
  list.each(
    [Ok(Some(key)), Error(ports.StoreUnavailable), Ok(Some(key))],
    process.send(stock, _),
  )
  let keys =
    ports.Keys(
      ..keys_in_turn(process.new_subject(), [], key),
      find_grant: fn(_, _) {
        let assert Ok(found) = process.receive(stock, 0)
        found
      },
    )
  let assert Error(refusal) = mcp_hub.key_for_call(keys, tool, person: "ada")
  assert refusal == mcp_hub.CatalogUnavailable
}

pub fn a_refusal_leaves_a_key_that_nothing_renews_test() -> Nil {
  let log = process.new_subject()
  let tool = mail_tool(catalog_support.personal(catalog_support.mail))
  let last = mail_key("at-1", None)
  let keys = keys_in_turn(log, [], #(last, <<1>>))
  let assert Ok(call) = mcp_hub.key_for_call(keys, tool, person: "ada")
  assert call.refused() == Ok(Nil)
  assert all(log) == []
}

pub fn a_refusal_leaves_a_shared_key_test() -> Nil {
  let log = process.new_subject()
  let assert Ok(shared) =
    vault.seal(
      catalog_support.vault(),
      "mail",
      vault.Everybody,
      "x-key",
      "http://mail:8080/mcp",
      "shared",
    )
  let keys =
    ports.Keys(
      ..catalog_support.keys(shared.url),
      find: fn(_, _) { Ok(Some(shared)) },
      expire: fn(_, _, version) {
        process.send(log, Expired(version))
        Ok(Nil)
      },
    )
  let tool = mail_tool(catalog_support.mail)
  let assert Ok(call) = mcp_hub.key_for_call(keys, tool, person: "ada")
  assert call.header != None
  assert call.refused() == Ok(Nil)
  assert all(log) == []
}
