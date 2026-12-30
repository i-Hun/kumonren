//// The way back from the provider of a server, and what it gives.

import gleam/bit_array
import gleam/crypto
import gleam/erlang/process
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import gleam/uri
import mcp_hub
import mcp_hub/catalog.{Entry, Everybody}
import mcp_hub/catalog_support
import mcp_hub/ports
import mcp_hub/sign_in
import mcp_hub/vault
import storage

const back = "https://hub.example/connections/callback/crm"

const answer =
  "{\"access_token\":\"at-1\",\"token_type\":\"bearer\",\"refresh_token\":\"rt-1\",\"expires_in\":7200}"

fn store(crm: String) -> mcp_hub.Catalog {
  catalog_support.store_of([#("crm", crm)])
}

fn crm() -> String {
  catalog_support.personal(catalog_support.crm)
}

/// The cookie, `state` and the PKCE challenge of a sign-in of `ada`.
fn begun() -> #(String, String, String) {
  let assert Ok(Some(#(cookie, address))) =
    mcp_hub.begin_person_sign_in(
      store(crm()),
      catalog_support.everything,
      "crm",
      "ada",
      back,
    )
  let assert Ok(#(_, query)) = string.split_once(address, "?")
  let assert Ok(fields) = uri.parse_query(query)
  let assert Ok(state) = list.key_find(fields, "state")
  let assert Ok(challenge) = list.key_find(fields, "code_challenge")
  #(cookie, state, challenge)
}

type Kept {
  Kept(
    grant: sign_in.Grant,
    seconds: Option(Int),
    entry: catalog.Entry,
    person: String,
  )
}

type Seen {
  Seen(
    ended: Result(String, storage.Failure),
    asked: Option(#(String, List(#(String, String)))),
    kept: Option(Kept),
  )
}

/// Ends the sign-in with a provider that gives this.
fn finish(
  text: String,
  scopes: List(String),
  person: String,
  returned: #(String, String),
  given: Result(String, ports.ProviderError),
) -> Seen {
  finish_after(
    text,
    scopes,
    person,
    returned,
    given,
    asked: mcp_hub.by_button,
    left: [],
  )
}

/// `left` are the servers that the person has disconnected.
fn finish_after(
  text: String,
  scopes: List(String),
  person: String,
  returned: #(String, String),
  given: Result(String, ports.ProviderError),
  asked how: mcp_hub.Asked,
  left left: List(String),
) -> Seen {
  let asked = process.new_subject()
  let kept = process.new_subject()
  let keys =
    ports.Keys(
      ..catalog_support.keys("https://crm.example/mcp"),
      left: fn(_) { Ok(left) },
      ask: fn(url, fields) {
        process.send(asked, #(url, fields))
        given
      },
      keep: fn(sealed: vault.Sealed, seconds, entry, _, person) {
        assert sealed.owner == vault.Person(person)
        assert sealed.url == "https://crm.example/mcp"
        let assert Ok(text) = vault.open(catalog_support.vault(), sealed)
        let assert Ok(grant) = sign_in.grant_from_text(text)
        process.send(kept, Kept(grant:, seconds:, entry:, person:))
        Ok(ports.KeyKept)
      },
    )
  let #(cookie, state) = returned
  let brought = #(cookie, state, "code-1")
  let ended =
    mcp_hub.finish_person_sign_in(
      store(text),
      keys,
      scopes,
      "crm",
      person,
      back,
      how,
      brought,
    )
  Seen(
    ended:,
    asked: process.receive(asked, 0) |> option.from_result,
    kept: process.receive(kept, 0) |> option.from_result,
  )
}

pub fn the_provider_gives_a_key_to_the_one_who_began_test() -> Nil {
  let #(cookie, state, challenge) = begun()
  let everything = catalog_support.everything
  let seen = finish(crm(), everything, "ada", #(cookie, state), Ok(answer))
  assert seen.ended == Ok("connected")
  let assert Some(#("https://login.example/token", fields)) = seen.asked
  let assert Ok(#(verifier, fields)) = list.key_pop(fields, "code_verifier")
  assert crypto.hash(crypto.Sha256, <<verifier:utf8>>)
    |> bit_array.base64_url_encode(False)
    == challenge
  assert fields
    == [
      #("grant_type", "authorization_code"),
      #("code", "code-1"),
      #("redirect_uri", back),
      #("client_id", "kumonren"),
      #("resource", "https://crm.example/mcp"),
    ]
  assert seen.kept
    == Some(Kept(
      grant: catalog_support.grant("at-1", Some("rt-1")),
      seconds: Some(7200),
      entry: Entry(name: "crm", scope: "team/sales", audience: Everybody),
      person: "ada",
    ))
}

/// Some providers have no client without a secret.
pub fn the_secret_of_our_client_goes_to_its_provider_alone_test() -> Nil {
  let #(cookie, state, _) = begun()
  let sent = fn(endpoint) {
    let assert Ok(sealed) =
      vault.seal(
        catalog_support.vault(),
        "crm",
        vault.Everybody,
        vault.client_secret_header,
        endpoint,
        "shh",
      )
    let asked = process.new_subject()
    let keys =
      ports.Keys(
        ..catalog_support.keys("https://crm.example/mcp"),
        find: fn(_, _) { Ok(Some(sealed)) },
        ask: fn(_, fields) {
          process.send(asked, fields)
          Ok(answer)
        },
      )
    let ended =
      mcp_hub.finish_person_sign_in(
        store(crm()),
        keys,
        catalog_support.everything,
        "crm",
        "ada",
        back,
        mcp_hub.by_button,
        #(cookie, state, "code-1"),
      )
    assert ended == Ok("connected")
    let assert Ok(fields) = process.receive(asked, 0)
    list.key_find(fields, "client_secret")
  }
  assert sent("https://login.example/token") == Ok("shh")
  // The text of the server has moved to another provider since it was kept.
  assert sent("https://old.example/token") == Error(Nil)
}

/// The provider is not even asked.
pub fn nobody_ends_what_another_one_began_test() -> Nil {
  let #(cookie, state, _) = begun()
  let #(other, _, _) = begun()
  let refused = Seen(Ok("attempt_refused"), None, None)
  let everything = catalog_support.everything
  let with = fn(text, scopes, person, returned) {
    finish(text, scopes, person, returned, Ok(answer))
  }
  assert with(crm(), everything, "bob", #(cookie, state)) == refused
  assert with(crm(), everything, "ada", #(other, state)) == refused
  assert with(crm(), everything, "ada", #(cookie, "")) == refused
  assert with(crm(), everything, "ada", #("", state)) == refused
  // The person has left the team meanwhile, or the server takes a shared key.
  assert with(crm(), ["installation"], "ada", #(cookie, state)) == refused
  assert with(catalog_support.crm, everything, "ada", #(cookie, state))
    == refused
  // The code would go to another provider than the one where the person was.
  use #(from, to) <- list.each([
    #("https://login.example/token", "https://evil.example/token"),
    #("https://login.example/authorize", "https://evil.example/authorize"),
    #("https://crm.example/mcp", "https://evil.example/mcp"),
    #("\"kumonren\"", "\"other\""),
  ])
  let moved = string.replace(crm(), from, to)
  assert with(moved, everything, "ada", #(cookie, state)) == refused
}

/// The person left it in another window while the provider asked for a password.
pub fn a_sign_in_to_the_hub_brings_nothing_back_test() -> Nil {
  let #(cookie, state, _) = begun()
  let ended = fn(how, left) {
    let scopes = catalog_support.everything
    let returned = #(cookie, state)
    let given = Ok(answer)
    finish_after(crm(), scopes, "ada", returned, given, asked: how, left:).ended
  }
  assert ended(mcp_hub.by_sign_in, []) == Ok("connected")
  assert ended(mcp_hub.by_sign_in, ["mail"]) == Ok("connected")
  assert ended(mcp_hub.by_sign_in, ["crm"]) == Ok("attempt_refused")
  assert ended(mcp_hub.by_button, ["crm"]) == Ok("connected")
}

pub fn an_answer_without_a_key_connects_nobody_test() -> Nil {
  let #(cookie, state, _) = begun()
  let ended = fn(given) {
    let seen =
      finish(crm(), catalog_support.everything, "ada", #(cookie, state), given)
    assert seen.kept == None
    seen.ended
  }
  assert ended(Error(ports.GrantOver)) == Ok("provider_refused")
  assert ended(Error(ports.ProviderSilent)) == Ok("provider_silent")
  let broken = fn(detail) {
    Error(storage.Defect("the provider of crm: " <> detail))
  }
  assert ended(Error(ports.ProviderBroken("status 401 invalid_client")))
    == broken("status 401 invalid_client")
  assert ended(Ok("{}")) == broken("no bearer token")
  assert ended(Ok("{\"access_token\":\"a\",\"token_type\":\"mac\"}"))
    == broken("no bearer token")
  // It would add a header to the request.
  assert ended(Ok("{\"access_token\":\"a\\nb\",\"token_type\":\"Bearer\"}"))
    == broken("a token that fits no header")
}

pub fn a_provider_may_say_less_test() -> Nil {
  let #(cookie, state, _) = begun()
  let seen =
    finish(
      crm(),
      catalog_support.everything,
      "ada",
      #(cookie, state),
      Ok("{\"access_token\":\"at\",\"token_type\":\"Bearer\",\"scope\":\"\"}"),
    )
  let assert Some(Kept(grant:, seconds: None, ..)) = seen.kept
  assert grant == catalog_support.grant("at", None)
}
