//// The company directory keeps the hub up to date over SCIM, and what it says
//// takes effect: access, keys and roles.

import api_keys
import audit
import directory_settings
import gleam/dynamic/decode
import gleam/http.{type Method, Delete, Get, Patch, Post, Put}
import gleam/http/request.{Request}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{Some}
import gleam/result
import gleam/string
import gleam/uri
import hub/api_session_support.{Browser}
import hub/company.{type Scim, Scim}
import hub/company_people
import hub/context.{type Context, Context}
import hub/directory_word
import hub/key_support
import hub/support
import people
import pog
import rights
import session_machines
import wisp/simulate

const token = "directory-0123456789abcdef0123456789abcdef"

/// A hub of a company whose directory gives the role `member` in a team of its
/// own for one group, and the administrator for another.
fn with_directory(run: fn(Context, String, String) -> Nil) -> Nil {
  use database <- support.with_database
  let team = support.fresh("t")
  let engineers = support.fresh("Engineers")
  let admins = support.fresh("Admins")
  let scim =
    Scim(
      keys: [directory_settings.digest(token)],
      issuer: "https://login.example",
      claim: "sub",
      groups: [
        #(
          string.lowercase(engineers),
          rights.Grant("team/" <> team, rights.Member),
        ),
        #(string.lowercase(admins), rights.Grant("company", rights.Lead)),
      ],
      allowed: [],
    )
  let context = Context(..support.hub(database, option.None), scim: Some(scim))
  run(context, engineers, admins)
}

fn send(
  context: Context,
  method: Method,
  path: String,
  body: String,
) -> #(Int, String) {
  let request =
    simulate.request(method, "/scim/v2/" <> path)
    |> simulate.header("authorization", "Bearer " <> token)
  let request = case body {
    "" -> request
    body -> simulate.string_body(request, body)
  }
  let answer = api_session_support.answer(context, request)
  #(answer.status, simulate.read_body(answer))
}

fn person(subject: String, active: Bool) -> Json {
  json.object([
    #("userName", json.string(subject <> "@acme.example")),
    #("externalId", json.string(subject)),
    #("displayName", json.string("Grace")),
    #("active", json.bool(active)),
    #("title", json.string("left out")),
  ])
}

fn add(context: Context, subject: String) -> String {
  let #(status, body) =
    send(context, Post, "Users", json.to_string(person(subject, True)))
  assert status == 201 as body
  support.text_of(body, "id")
}

fn group(context: Context, name: String, members: List(String)) -> String {
  let body =
    json.object([
      #("displayName", json.string(name)),
      #(
        "members",
        json.array(members, fn(id) {
          json.object([#("value", json.string(id))])
        }),
      ),
    ])
  let #(status, body) = send(context, Post, "Groups", json.to_string(body))
  assert status == 201 as body
  support.text_of(body, "id")
}

/// The way in which Microsoft Entra ID sends it.
fn set_active(context: Context, id: String, active: String) -> Int {
  let body =
    "{\"Operations\":[{\"op\":\"Replace\",\"path\":\"active\",\"value\":\""
    <> active
    <> "\"}]}"
  send(context, Patch, "Users/" <> id, body).0
}

/// The session of a sign-in that went well, and the id of the person.
fn enter(context: Context, subject: String) -> #(String, String) {
  let entered = api_session_support.through_provider(context, subject, "Grace")
  let assert Some(cookie) = api_session_support.session_of(entered)
  let #(status, body) = me(context, cookie)
  assert status == 200 as body
  let assert Ok(id) =
    json.parse(body, decode.at(["person", "id"], decode.string))
    |> result.lazy_or(fn() {
      json.parse(body, decode.at(["id"], decode.string))
    })
  #(cookie, id)
}

fn me(context: Context, cookie: String) -> #(Int, String) {
  let request = api_session_support.ask(Browser(cookie, ""), Get, "/api/v1/me")
  let context =
    Context(
      ..context,
      company: Some(api_session_support.provider("somebody", "Grace")),
    )
  let answer = api_session_support.answer(context, request)
  #(answer.status, simulate.read_body(answer))
}

fn turned_away(context: Context, subject: String) -> Nil {
  api_session_support.through_provider(context, subject, "Grace")
  |> api_session_support.sign_in_failed("disabled")
}

fn holds(database: pog.Connection, person: String, scope: String) -> Bool {
  rights.check(rights.postgres(database), person:, action: rights.Write, scope:)
  == Ok(Nil)
}

fn team_of(context: Context, group_name: String) -> String {
  let assert Some(scim) = context.scim
  let assert Ok(grant) =
    list.key_find(scim.groups, string.lowercase(group_name))
  grant.scope
}

fn key_state(context: Context, id: String) -> api_keys.State {
  let assert Ok(Some(#(_, state))) = api_keys.find(context.database, key_id: id)
  state
}

/// The sign-in provider says that the directory calls this subject `claim`.
fn word(
  context: Context,
  scim: Scim,
  claim: option.Option(String),
  subject: String,
) -> Result(Nil, people.Unrecorded) {
  directory_word.seen(
    context.database,
    fn(_) { Ok(Some(scim)) },
    fn(_) { claim },
    subject,
  )
}

pub fn without_the_setting_there_is_no_such_address_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, option.None)
  assert send(context, Get, "Users", "").0 == 404
}

pub fn only_the_key_of_the_directory_opens_it_test() -> Nil {
  use context, _, _ <- with_directory
  let ask = fn(key) {
    let request =
      simulate.request(Get, "/scim/v2/ServiceProviderConfig")
      |> simulate.header("authorization", "Bearer " <> key)
    api_session_support.answer(context, request).status
  }
  assert ask(token) == 200
  assert ask(support.access_token) == 401
  assert ask("") == 401
}

/// The steps of a change of the key: no request of the directory is refused,
/// whichever of the two it shows, and afterwards the old one opens nothing.
pub fn the_directory_changes_its_key_without_a_refusal_test() -> Nil {
  use context, _, _ <- with_directory
  let assert Some(before) = context.scim
  let next = "directory-of-tomorrow-0123456789abcdef"
  let digest = directory_settings.digest
  let both = Scim(..before, keys: [digest(token), digest(next)])
  let after = Scim(..before, keys: [digest(next)])
  let ask = fn(scim, key) {
    let request =
      simulate.request(Get, "/scim/v2/Users")
      |> simulate.header("authorization", "Bearer " <> key)
    let context = Context(..context, scim: Some(scim))
    api_session_support.answer(context, request).status
  }
  assert ask(before, next) == 401
  assert ask(both, token) == 200
  assert ask(both, next) == 200
  assert ask(both, support.access_token) == 401
  assert ask(both, "") == 401
  assert ask(after, next) == 200
  assert ask(after, token) == 401
}

pub fn who_leaves_the_company_loses_access_keys_and_roles_test() -> Nil {
  use context, engineers, _ <- with_directory
  let subject = api_session_support.fresh_subject()
  let user = add(context, subject)
  let group_id = group(context, engineers, [user])
  let team = team_of(context, engineers)

  // The role is there before the first sign-in, which needs no approval.
  let approval = Context(..context, door: people.ApprovedOnly(option.None))
  let #(cookie, id) = enter(approval, subject)
  assert holds(context.database, id, team)
  let key = key_support.key(context, id)
  let assert Ok(#(_, bearer)) =
    session_machines.register(context.database, id, "")

  assert set_active(context, user, "False") == 200
  assert me(context, cookie).0 == 401
  turned_away(context, subject)
  assert key_state(context, key.id) == api_keys.Revoked
  assert !holds(context.database, id, team)
  // A repeat, and a change of the group that arrives late.
  assert set_active(context, user, "False") == 200
  let late =
    "{\"Operations\":[{\"op\":\"add\",\"path\":\"members\",\"value\":[{\"value\":\""
    <> user
    <> "\"}]}]}"
  assert send(context, Patch, "Groups/" <> group_id, late).0 == 200
  assert !holds(context.database, id, team)

  assert set_active(context, user, "True") == 200
  let #(_, again) = enter(context, subject)
  assert again == id
  assert holds(context.database, id, team)
  // Nothing comes back that was ended.
  assert session_machines.claim(context.database, bearer)
    == Error(session_machines.Denied)
  assert me(context, cookie).0 == 401
  assert key_state(context, key.id) == api_keys.Revoked
}

pub fn who_is_removed_comes_back_under_the_same_id_test() -> Nil {
  use context, engineers, _ <- with_directory
  let subject = api_session_support.fresh_subject()
  let user = add(context, subject)
  let group_id = group(context, engineers, [user])
  let #(cookie, id) = enter(context, subject)

  assert send(context, Delete, "Users/" <> user, "").0 == 204
  assert me(context, cookie).0 == 401
  assert !holds(context.database, id, team_of(context, engineers))
  turned_away(context, subject)
  // A repeat, and changes that arrive after the removal.
  assert send(context, Delete, "Users/" <> user, "").0 == 404
  assert set_active(context, user, "True") == 404
  let #(_, members) = send(context, Get, "Groups/" <> group_id, "")
  assert !string.contains(members, user)

  assert add(context, subject) == user
  assert enter(context, subject).1 == id
}

pub fn a_role_goes_with_the_group_and_a_role_given_by_hand_stays_test() -> Nil {
  use context, engineers, _ <- with_directory
  let subject = api_session_support.fresh_subject()
  let user = add(context, subject)
  let group_id = group(context, engineers, [user])
  let #(_, id) = enter(context, subject)
  use admin <- company_people.with_administrator(context.database)
  let by_hand = company_people.team_of(context.database, admin, id)

  let remove =
    "{\"Operations\":[{\"op\":\"remove\",\"path\":\"members[value eq \\\""
    <> user
    <> "\\\"]\"}]}"
  assert send(context, Patch, "Groups/" <> group_id, remove).0 == 200
  assert send(context, Patch, "Groups/" <> group_id, remove).0 == 200
  assert !holds(context.database, id, team_of(context, engineers))
  assert holds(context.database, id, "team/" <> by_hand)
}

/// As `hub/scim_setting` makes a company with a list: a new person waits.
fn listed(context: Context, group_name: String) -> Context {
  let assert Some(scim) = context.scim
  let scim = Scim(..scim, allowed: [string.lowercase(group_name)])
  Context(..context, scim: Some(scim), door: people.ApprovedOnly(option.None))
}

fn waits(context: Context, subject: String) -> Nil {
  let entered = api_session_support.through_provider(context, subject, "Grace")
  assert api_session_support.session_of(entered) == option.None
}

fn leave(context: Context, group_id: String, user: String) -> Nil {
  let remove =
    "{\"Operations\":[{\"op\":\"remove\",\"path\":\"members[value eq \\\""
    <> user
    <> "\\\"]\"}]}"
  assert send(context, Patch, "Groups/" <> group_id, remove).0 == 200
}

pub fn with_a_list_of_groups_only_their_members_are_let_in_test() -> Nil {
  use context, _, _ <- with_directory
  let staff = support.fresh("Staff")
  let other = support.fresh("Other")
  let context = listed(context, staff)
  let subject = api_session_support.fresh_subject()
  let user = add(context, subject)
  let _ = group(context, other, [user])
  waits(context, subject)

  let group_id = group(context, staff, [user])
  let #(cookie, id) = enter(context, subject)
  let key = key_support.key(context, id)

  leave(context, group_id, user)
  assert me(context, cookie).0 == 401
  assert context.is_active(id) == Ok(False)
  waits(context, subject)

  // Nothing of theirs went, so joining again gives it all back.
  let back =
    "{\"Operations\":[{\"op\":\"add\",\"path\":\"members\",\"value\":[{\"value\":\""
    <> user
    <> "\"}]}]}"
  assert send(context, Patch, "Groups/" <> group_id, back).0 == 200
  assert enter(context, subject).1 == id
  assert context.is_active(id) == Ok(True)
  assert key_state(context, key.id) != api_keys.Revoked

  assert send(context, Delete, "Groups/" <> group_id, "").0 == 204
  assert context.is_active(id) == Ok(False)
}

pub fn a_person_who_comes_before_their_group_keeps_what_is_theirs_test() -> Nil {
  use context, _, _ <- with_directory
  let subject = api_session_support.fresh_subject()
  let #(_, id) = enter(context, subject)
  let key = key_support.key(context, id)
  let assert Ok(#(_, bearer)) =
    session_machines.register(context.database, id, "")
  use admin <- company_people.with_administrator(context.database)
  let by_hand = company_people.team_of(context.database, admin, id)

  let staff = support.fresh("Staff")
  let context = listed(context, staff)
  let user = add(context, subject)
  assert context.is_active(id) == Ok(False)
  assert holds(context.database, id, "team/" <> by_hand)

  let _ = group(context, staff, [user])
  assert enter(context, subject).1 == id
  assert key_state(context, key.id) != api_keys.Revoked
  assert session_machines.claim(context.database, bearer)
    != Error(session_machines.Denied)
}

pub fn the_provider_word_brings_the_list_up_to_date_test() -> Nil {
  use context, _, _ <- with_directory
  let held = api_session_support.fresh_subject()
  let unknown = api_session_support.fresh_subject()
  let _ = add(context, held)
  let #(first, _) = enter(context, held)
  let #(second, _) = enter(context, unknown)

  // The list is set afterwards, and the directory changes nothing.
  let context = listed(context, support.fresh("Staff"))
  let assert Some(scim) = context.scim
  let assert Ok(Nil) = word(context, scim, Some(held), held)
  let assert Ok(Nil) = word(context, scim, option.None, unknown)
  assert me(context, first).0 == 401
  assert me(context, second).0 == 401
}

pub fn what_an_administrator_decided_stands_test() -> Nil {
  use context, engineers, _ <- with_directory
  let subject = api_session_support.fresh_subject()
  let user = add(context, subject)
  let #(_, id) = enter(context, subject)
  let assert Ok(Nil) =
    people.disable(context.people, person_id: id, by: audit.Installation)

  let #(status, _) =
    send(context, Put, "Users/" <> user, json.to_string(person(subject, True)))
  assert status == 200
  let _ = group(context, engineers, [user])
  turned_away(context, subject)
  assert !holds(context.database, id, team_of(context, engineers))
}

pub fn the_last_administrator_does_not_disappear_test() -> Nil {
  use context, _, admins <- with_directory
  use first <- company_people.with_administrator(context.database)
  let store = rights.postgres(context.database)
  let subject = api_session_support.fresh_subject()
  let user = add(context, subject)
  let group_id = group(context, admins, [user])
  let #(_, id) = enter(context, subject)
  let assert Ok(Nil) = rights.require_administrator(store, person: id)
  // Now this person is the only one.
  let assert Ok(Nil) =
    rights.remove_person(store, member: first, by: "installation")

  assert send(context, Delete, "Groups/" <> group_id, "").0 == 204
  assert rights.require_administrator(store, person: id) == Ok(Nil)
  assert set_active(context, user, "False") == 200
  turned_away(context, subject)
  assert rights.require_administrator(store, person: id) == Ok(Nil)

  let assert Ok(Nil) =
    rights.remove_person(store, member: id, by: "installation")
  let assert Ok(_) = rights.first_administrator(store, person: first)
  Nil
}

pub fn a_directory_finds_what_it_sent_test() -> Nil {
  use context, engineers, _ <- with_directory
  let subject = api_session_support.fresh_subject()
  let user = add(context, subject)
  let find = fn(path: String) { send(context, Get, path, "") }
  let filtered = fn(resource, filter) {
    let request =
      simulate.request(Get, "/scim/v2/" <> resource)
      |> simulate.header("authorization", "Bearer " <> token)
    let request =
      Request(..request, query: Some("filter=" <> uri.percent_encode(filter)))
    let answer = api_session_support.answer(context, request)
    #(answer.status, simulate.read_body(answer))
  }
  let #(status, body) =
    filtered("Users", "userName eq \"" <> subject <> "@acme.example\"")
  assert status == 200 && string.contains(body, user) as body
  let #(_, body) = filtered("Users", "externalId eq \"" <> subject <> "\"")
  assert string.contains(body, "\"totalResults\":1") as body
  let #(_, body) = filtered("Users", "externalId eq \"nobody\"")
  assert string.contains(body, "\"totalResults\":0") as body
  assert filtered("Users", "title co \"x\"").0 == 400

  let group_id = group(context, engineers, [user])
  let #(_, body) = filtered("Groups", "displayName eq \"" <> engineers <> "\"")
  assert string.contains(body, user) as body
  let #(_, body) = find("Groups/" <> group_id <> "?excludedAttributes=members")
  assert !string.contains(body, user) as body

  let twice =
    send(context, Post, "Users", json.to_string(person(subject, True)))
  assert twice.0 == 409 && string.contains(twice.1, "uniqueness")
  // A member who has not arrived yet: nothing is written.
  let early =
    "{\"Operations\":[{\"op\":\"add\",\"path\":\"members\",\"value\":[{\"value\":\"0123\"}]}]}"
  assert send(context, Patch, "Groups/" <> group_id, early).0 == 400
  assert send(context, Post, "Users", "{").0 == 400
}

/// A provider sends thousands of changes of one large group.
pub fn a_change_of_a_group_writes_only_who_came_and_went_test() -> Nil {
  use context, engineers, _ <- with_directory
  let user = fn() { add(context, api_session_support.fresh_subject()) }
  let #(stays, leaves, comes) = #(user(), user(), user())
  let group_id = group(context, engineers, [stays, leaves])
  let written = fn() {
    let assert Ok(found) =
      pog.query(
        "select entry_id || ' ' || xmin::text from directory.membership
        where group_id = $1",
      )
      |> pog.parameter(pog.text(group_id))
      |> pog.returning(decode.at([0], decode.string))
      |> pog.execute(context.database)
    list.map(found.rows, fn(row) {
      let assert Ok(written) = string.split_once(row, " ")
      written
    })
  }
  let before = list.key_find(written(), stays)
  let change =
    "{\"Operations\":[{\"op\":\"add\",\"path\":\"members\",\"value\":[{\"value\":\""
    <> comes
    <> "\"}]},{\"op\":\"remove\",\"path\":\"members\",\"value\":[{\"value\":\""
    <> leaves
    <> "\"}]}]}"
  assert send(context, Patch, "Groups/" <> group_id, change).0 == 200
  let after = written()
  assert list.key_find(after, stays) == before
  assert list.map(after, fn(row) { row.0 }) |> list.sort(string.compare)
    == list.sort([stays, comes], string.compare)
}

/// A provider that gives each application another subject: the directory knows
/// people by a claim, and the sign-in says who that is.
pub fn a_put_that_leaves_attributes_out_lets_nobody_in_test() -> Nil {
  use context, _, _ <- with_directory
  let subject = api_session_support.fresh_subject()
  let user = add(context, subject)
  assert set_active(context, user, "False") == 200
  let body = "{\"userName\":\"" <> subject <> "@acme.example\"}"
  let #(status, body) = send(context, Put, "Users/" <> user, body)
  assert status == 200 as body
  assert string.contains(body, "\"active\":false")
    && string.contains(body, "\"externalId\":\"" <> subject <> "\"")
    as body
  turned_away(context, subject)
  // Neither yes nor no.
  assert set_active(context, user, "perhaps") == 400
}

pub fn who_is_removed_before_the_first_sign_in_stays_out_test() -> Nil {
  use context, _, _ <- with_directory
  let assert Some(scim) = context.scim
  let scim = Scim(..scim, claim: "oid")
  let context = Context(..context, scim: Some(scim))
  let object = api_session_support.fresh_subject()
  let user = add(context, object)
  assert send(context, Delete, "Users/" <> user, "").0 == 204
  let subject = api_session_support.fresh_subject()
  let assert Ok(Nil) = word(context, scim, Some(object), subject)
  turned_away(context, subject)
}

pub fn with_a_claim_of_its_own_the_sign_in_names_the_person_test() -> Nil {
  use context, engineers, _ <- with_directory
  let assert Some(scim) = context.scim
  let scim = Scim(..scim, claim: "oid")
  let context = Context(..context, scim: Some(scim))
  let object = api_session_support.fresh_subject()
  let user = add(context, object)
  let _ = group(context, engineers, [user])
  let subject = api_session_support.fresh_subject()

  let assert Ok(Nil) = word(context, scim, Some(object), subject)
  let assert Ok(Nil) = word(context, scim, Some("unknown"), "x")
  let #(cookie, id) = enter(context, subject)
  assert holds(context.database, id, team_of(context, engineers))

  assert set_active(context, user, "False") == 200
  assert me(context, cookie).0 == 401
  turned_away(context, subject)
}

/// The claim is an address that the company gives to somebody else later.
pub fn a_claim_that_passes_to_another_person_takes_the_roles_along_test() -> Nil {
  use context, engineers, _ <- with_directory
  let assert Some(scim) = context.scim
  let scim = Scim(..scim, claim: "email")
  let context = Context(..context, scim: Some(scim))
  let address = api_session_support.fresh_subject()
  let user = add(context, address)
  let _ = group(context, engineers, [user])
  let first = api_session_support.fresh_subject()
  let assert Ok(Nil) = word(context, scim, Some(address), first)
  let #(_, before) = enter(context, first)
  assert holds(context.database, before, team_of(context, engineers))

  let next = api_session_support.fresh_subject()
  let assert Ok(Nil) = word(context, scim, Some(address), next)
  let #(_, after) = enter(context, next)
  assert holds(context.database, after, team_of(context, engineers))
  assert !holds(context.database, before, team_of(context, engineers))
}
