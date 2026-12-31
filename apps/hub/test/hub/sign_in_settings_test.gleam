//// An administrator adds a second provider of sign-in in the web, and people of
//// both work side by side.

import audit
import gleam/dynamic/decode
import gleam/http.{Delete, Get, Put}
import gleam/http/response
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/action_log_support as log
import hub/api_session_support
import hub/context.{Context}
import hub/emergency_support
import hub/router
import hub/setup/service
import hub/sign_in_settings_support.{type World, World} as fixture
import people
import people_background as away
import pog
import rights
import sign_in_providers
import wisp/simulate

fn save(world: World, more: List(#(String, json.Json))) -> #(Int, String) {
  let path = "sign-in-providers/" <> world.name
  fixture.send(world, world.admin, Put, path, Some(fixture.form(world, more)))
}

fn revision(answer: #(Int, String)) -> #(String, json.Json) {
  let assert #(200, body) = answer
  let assert Ok(found) = json.parse(body, decode.at(["revision"], decode.int))
  #("revision", json.int(found))
}

fn admit(world: World) -> Nil {
  let assert Some(id) = fixture.partner_id(world)
  let body = json.object([#("admitted", json.bool(True))])
  let path = "people/" <> id <> "/access"
  let assert #(200, _) = fixture.send(world, world.admin, Put, path, Some(body))
  Nil
}

fn ways(world: World) -> String {
  simulate.request(Get, "/api/v1/sign-in")
  |> router.handle(world.context)
  |> simulate.read_body
}

fn invalid(field: String) -> #(Int, String) {
  #(422, "{\"error\":\"invalid\",\"field\":\"" <> field <> "\"}")
}

pub fn people_of_two_providers_work_side_by_side_test() -> Nil {
  use world <- fixture.world
  assert !string.contains(ways(world), "others")
  let _ = revision(save(world, []))
  let shown = ways(world)
  assert string.contains(
    shown,
    "{\"label\":\"Partner company\",\"path\":\"/login/company?to=app&provider="
      <> world.name
      <> "\",\"terminal_path\":\"/login/terminal?provider="
      <> world.name
      <> "\"}",
  )

  // The same subject as the administrator, and somebody else all the same: a
  // new person, who waits and has no role.
  api_session_support.sign_in_failed(fixture.signs_in(world), "waiting")
  let assert Some(id) = fixture.partner_id(world)
  assert id != world.admin_id
  // Whoever decides about them sees where they come from.
  let assert #(200, listed) =
    fixture.send(world, world.admin, Get, "people", None)
  assert string.contains(listed, "\"issuer\":\"" <> world.issuer <> "\"")
  admit(world)
  let assert Some(session) =
    api_session_support.session_of(fixture.signs_in(world))
  assert fixture.status_of(world, session) == 200
  assert fixture.status_of(world, world.admin.cookie) == 200
  assert rights.require_administrator(rights.postgres(world.database), id)
    == Error(rights.Denied)
}

/// The setting names a subject at the provider of the environment.
pub fn nobody_of_another_provider_is_the_first_administrator_test() -> Nil {
  use world <- fixture.world
  let _ = revision(save(world, []))
  let named = Some(people.AdministratorSubject(world.subject))
  let context =
    Context(..world.context, door: people.Everybody(first_administrator: named))
  let store = rights.postgres(world.database)
  let assert Ok(Nil) =
    rights.remove_person(store, member: world.admin_id, by: "installation")
  api_session_support.sign_in_failed(
    fixture.signs_in(World(..world, context:)),
    "waiting",
  )
  let assert Some(id) = fixture.partner_id(world)
  assert rights.require_administrator(store, id) == Error(rights.Denied)
}

pub fn a_provider_may_admit_its_people_at_once_test() -> Nil {
  use world <- fixture.world
  let _ = revision(save(world, [#("admits_everybody", json.bool(True))]))
  assert api_session_support.session_of(fixture.signs_in(world)) != None
}

pub fn a_code_goes_only_to_the_provider_that_was_asked_test() -> Nil {
  use world <- fixture.world
  let _ = revision(save(world, [#("admits_everybody", json.bool(True))]))
  // The other provider answers in the browser that left for this one.
  let #(cookie, state) = fixture.leaves(world)
  api_session_support.sign_in_failed(
    fixture.comes_back(world, cookie, state, "&code=good"),
    "refused",
  )
  let #(cookie, state) = fixture.leaves(world)
  api_session_support.sign_in_failed(
    fixture.comes_back(
      world,
      cookie,
      state,
      "&code=partner&iss=https%3A%2F%2Flogin.example",
    ),
    "start_again",
  )
  let #(cookie, state) = fixture.leaves(world)
  let iss = "&iss=https%3A%2F%2F" <> world.name <> ".example"
  let back = fixture.comes_back(world, cookie, state, "&code=partner" <> iss)
  assert api_session_support.session_of(back) != None
}

pub fn turning_a_provider_off_signs_its_people_out_test() -> Nil {
  use world <- fixture.world
  let open = #("admits_everybody", json.bool(True))
  let first = revision(save(world, [open]))
  let assert Some(session) =
    api_session_support.session_of(fixture.signs_in(world))
  let assert Some(id) = fixture.partner_id(world)
  let #(cookie, state) = fixture.leaves(world)

  let kept = #("client_secret", json.null())
  let off = #("enabled", json.bool(False))
  let second = revision(save(world, [open, kept, off, first]))
  assert fixture.status_of(world, session) == 401
  assert fixture.status_of(world, world.admin.cookie) == 200
  assert people.is_active(world.context.people, person_id: id) == Ok(False)
  assert !string.contains(ways(world), "others")
  // Also somebody who had left before.
  api_session_support.sign_in_failed(
    fixture.comes_back(world, cookie, state, "&code=partner"),
    "refused",
  )

  // On again with the secret that was kept: the same person.
  let _ = revision(save(world, [open, kept, second]))
  assert api_session_support.session_of(fixture.signs_in(world)) != None
  assert fixture.partner_id(world) == Some(id)

  let path = "sign-in-providers/" <> world.name
  assert fixture.send(world, world.admin, Delete, path, None).0 == 204
  assert fixture.send(world, world.admin, Delete, path, None).0 == 404
  assert people.is_active(world.context.people, person_id: id) == Ok(False)
}

pub fn nobody_comes_in_while_the_provider_is_turned_off_test() -> Nil {
  use world <- fixture.world
  let _ = revision(save(world, [#("admits_everybody", json.bool(True))]))
  let #(cookie, state) = fixture.leaves(world)
  api_session_support.sign_in_failed(
    fixture.comes_back(world, cookie, state, "&code=late"),
    "refused",
  )
  assert fixture.partner_id(world) == None
}

/// The code of a grant is with the provider while an administrator turns it off:
/// nothing vouches for the person afterwards.
pub fn no_grant_is_kept_while_the_provider_is_turned_off_test() -> Nil {
  use world <- fixture.world
  let _ = revision(save(world, [#("admits_everybody", json.bool(True))]))
  let store = world.context.people
  let assert Some(session) =
    api_session_support.session_of(fixture.signs_in(world))
  let assert Some(id) = fixture.partner_id(world)
  let asks = fn(code) {
    let #(cookie, state) = fixture.leaves_for_grant(world, session)
    let cookies = session <> "; " <> cookie
    fixture.comes_back(world, cookies, state, "&code=" <> code)
  }
  let _ = asks("partner")
  assert away.grant(store, id) == Ok(people.Given)
  let assert Ok(Nil) = away.withdraw_grant(store, id)
  let assert Ok(Nil) = away.allow_grant(store, id)

  let _ = asks("late")
  assert away.grant(store, id) == Ok(people.Absent)
  assert people.is_active(store, person_id: id) == Ok(False)
  assert away.may_go_on(store, world.context.company, id) == Ok(False)
}

/// Whoever comes in here would cut the branch they sit on.
pub fn an_administrator_does_not_turn_off_their_own_way_in_test() -> Nil {
  use world <- fixture.world
  let open = #("admits_everybody", json.bool(True))
  let first = revision(save(world, [open]))
  let signed = fixture.signs_in(world)
  let assert Some(session) = api_session_support.session_of(signed)
  let assert Some(id) = fixture.partner_id(world)
  let store = rights.postgres(world.database)
  let assert Ok(_) =
    rights.change_role(
      store,
      scope: "company",
      member: id,
      role: Some(rights.Lead),
      seen: 0,
      person: world.admin_id,
    )
  let me =
    simulate.request(Get, "/api/v1/me")
    |> simulate.header("cookie", session)
    |> router.handle(world.context)
    |> simulate.read_body
  let own =
    World(..world, admin: api_session_support.Browser(session, key_of(me)))
  let off = [#("enabled", json.bool(False)), open, first]
  assert save(own, off) == #(409, "{\"error\":\"shuts_you_out\"}")
  let path = "sign-in-providers/" <> world.name
  assert fixture.send(own, own.admin, Delete, path, None).0 == 409
  assert fixture.status_of(world, session) == 200
  let _ = revision(save(world, off))
  let assert Ok(Nil) =
    rights.remove_person(store, member: id, by: "installation")
  Nil
}

fn key_of(me: String) -> String {
  let assert Ok(key) = json.parse(me, decode.at(["form_key"], decode.string))
  key
}

pub fn a_wrong_provider_is_not_stored_test() -> Nil {
  use world <- fixture.world
  use #(field, more) <- list.each([
    #("label", [#("label", json.string(" "))]),
    #("issuer", [#("issuer", json.string("http://partner.example"))]),
    // That of the environment is not in the hands of the web.
    #("issuer", [#("issuer", json.string("https://login.example"))]),
    #("client_id", [#("client_id", json.string(""))]),
    #("client_secret", [#("client_secret", json.null())]),
    #("client_secret", [#("client_secret", json.string(""))]),
    #("params", [#("params", json.string("state=mine"))]),
    #("required_claim", [#("required_claim", json.string("hd"))]),
  ])
  assert save(world, more) == invalid(field)
  assert sign_in_providers.all(world.database) == Ok([])
}

pub fn a_stored_secret_stays_with_its_issuer_test() -> Nil {
  use world <- fixture.world
  let first = revision(save(world, []))
  let elsewhere = #("issuer", json.string("https://evil.example"))
  let kept = #("client_secret", json.null())
  assert save(world, [elsewhere, kept, first]) == invalid("issuer")
  // With a new secret either: its people would become others.
  assert save(world, [elsewhere, first]).0 == 409
  // Somebody else was first.
  let _ = revision(save(world, [first]))
  assert save(world, [first]).0 == 409
  assert save(world, [kept, first]).0 == 409
}

pub fn a_taken_name_or_issuer_is_named_test() -> Nil {
  use world <- fixture.world
  let _ = revision(save(world, []))
  let elsewhere = #("issuer", json.string("https://elsewhere.example"))
  assert save(world, [elsewhere])
    == #(409, "{\"error\":\"sign_in_name_taken\"}")
  assert save(World(..world, name: world.name <> "-2"), [])
    == #(409, "{\"error\":\"sign_in_issuer_taken\"}")
}

pub fn only_an_administrator_and_never_the_secret_test() -> Nil {
  use world <- fixture.world
  let before = log.mark(world.database)
  let #(_, answered) = save(world, [])
  let assert #(200, shown) =
    fixture.send(world, world.admin, Get, "sign-in-settings", None)
  assert string.contains(shown, "\"state\":\"ready\"")
  assert string.contains(
    shown,
    "\"callback\":\"https://hub.example/auth/callback\"",
  )
  let assert Ok(row) =
    pog.query("select p::text from people.sign_in_provider p where name = $1")
    |> pog.parameter(pog.text(world.name))
    |> pog.returning(decode.at([0], decode.string))
    |> pog.execute(world.database)
  let entries = log.after(world.database, before)
  list.each(
    [answered, shown, string.inspect(row), string.inspect(entries)],
    fn(text) {
      assert !string.contains(text, fixture.client_secret)
    },
  )
  let target = "sign-in-provider/" <> world.name
  assert log.who(log.targeting(entries, target))
    == [
      #(
        "sign_in.provider.added",
        audit.Person(world.admin_id),
        None,
        audit.Done,
      ),
    ]

  let _ = admitted_partner(world)
  let assert Some(session) =
    api_session_support.session_of(fixture.signs_in(world))
  let partner = api_session_support.Browser(session, "")
  assert fixture.send(world, partner, Get, "sign-in-settings", None).0 == 403
}

fn admitted_partner(world: World) -> Nil {
  let _ = fixture.signs_in(world)
  admit(world)
}

/// Without the secret of the vault the provider gives no answer. Its people stay
/// signed in, and the emergency account does not need it.
pub fn a_closed_vault_ends_no_session_test() -> Nil {
  use world <- fixture.world
  let _ = revision(save(world, []))
  let get = fixture.reader()
  let setting = fn(name) {
    case name {
      "KUMONREN_MCP_SECRET" -> None
      _ -> get(name)
    }
  }
  let installation =
    service.Dependencies(..world.context.installation, setting:)
  let world = World(..world, context: Context(..world.context, installation:))
  let assert #(200, shown) =
    fixture.send(world, world.admin, Get, "sign-in-settings", None)
  assert string.contains(shown, "\"state\":\"key_closed\"")
  assert string.contains(shown, "\"vault\":false")
  assert save(world, []) == #(409, "{\"error\":\"key_closed\"}")
  emergency_support.switch(world.context, True)
  let local = emergency_support.entered(world.context)
  assert fixture.send(world, local, Get, "sign-in-settings", None).0 == 200
  emergency_support.switch(world.context, False)
}

pub fn a_terminal_asks_which_provider_test() -> Nil {
  use world <- fixture.world
  let away = fn(path) {
    let answer = router.handle(simulate.request(Get, path), world.context)
    let assert Ok(address) = response.get_header(answer, "location")
    address
  }
  assert string.starts_with(away("/login/terminal"), "https://login.example")
  let _ = revision(save(world, []))
  assert away("/login/terminal") == "/app/?signin=terminal"
  assert string.starts_with(
    away("/login/terminal?provider="),
    "https://login.example",
  )
  assert string.starts_with(
    away("/login/terminal?provider=" <> world.name),
    "https://partner.example",
  )
  assert away("/login/terminal?provider=nobody") == "/app/?signin=refused"
  // The first administrator is verified at the provider of the environment.
  let challenge = string.repeat("a", 32)
  assert string.starts_with(
    away("/login/terminal?setup_verify=" <> challenge),
    "https://login.example",
  )
}
