//// An administrator sets in the web what the hub takes from the directory of the
//// company, and gives the directory its keys.

import audit
import directory
import directory_settings
import gleam/dynamic/decode
import gleam/http.{Delete, Get, Post, Put}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/action_log_support as log
import hub/api_session_support.{type Browser}
import hub/company.{Scim}
import hub/context.{Context}
import hub/emergency_support
import hub/router
import hub/sign_in_settings_support.{type World, World} as fixture
import hub/support
import people
import rights
import wisp/simulate

const path = "directory-settings"

fn settings(groups: List(String), allowed: List(String)) -> Json {
  json.object([
    #("claim", json.string("sub")),
    #("role_groups", json.array(groups, json.string)),
    #("allowed_groups", json.array(allowed, json.string)),
  ])
}

fn save(
  world: World,
  by: Browser,
  settings: Json,
  revision: Option(Int),
) -> #(Int, String) {
  json.object([
    #("settings", settings),
    #("revision", json.nullable(revision, json.int)),
  ])
  |> Some
  |> fixture.send(world, by, Put, path, _)
}

fn shown(world: World, field: String, decoder: decode.Decoder(a)) -> a {
  let assert #(200, body) =
    fixture.send(world, world.admin, Get, "sign-in-settings", None)
  let assert Ok(found) =
    json.parse(body, decode.at(["directory", field], decoder))
  found
}

fn revision(world: World) -> Option(Int) {
  shown(world, "revision", decode.optional(decode.int))
}

fn new_key(world: World) -> #(String, String) {
  let assert #(201, body) =
    fixture.send(world, world.admin, Post, "directory-keys", None)
  #(support.text_of(body, "id"), support.text_of(body, "key"))
}

fn over_scim(
  world: World,
  key: String,
  path: String,
  body: String,
) -> #(Int, String) {
  let request = case body {
    "" -> simulate.request(Get, "/scim/v2/" <> path)
    body ->
      simulate.request(Post, "/scim/v2/" <> path)
      |> simulate.string_body(body)
  }
  let answer =
    simulate.header(request, "authorization", "Bearer " <> key)
    |> router.handle(world.context)
  #(answer.status, simulate.read_body(answer))
}

fn add_user(world: World, key: String, subject: String) -> String {
  let #(status, body) =
    over_scim(
      world,
      key,
      "Users",
      "{\"userName\":\"" <> subject <> "\",\"active\":true}",
    )
  assert status == 201 as body
  support.text_of(body, "id")
}

fn add_group(world: World, key: String, name: String, user: String) -> Nil {
  let #(status, body) =
    over_scim(
      world,
      key,
      "Groups",
      "{\"displayName\":\""
        <> name
        <> "\",\"members\":[{\"value\":\""
        <> user
        <> "\"}]}",
    )
  assert status == 201 as body
  Nil
}

pub fn the_directory_works_with_keys_of_the_web_test() -> Nil {
  use world <- fixture.world
  assert over_scim(world, "", "Users", "").0 == 404
  assert !shown(world, "on", decode.bool)
  let before = log.mark(world.database)
  let #(id, key) = new_key(world)
  let #(next, second) = new_key(world)
  assert shown(world, "on", decode.bool)
  // Both hold while the directory changes from one to the other.
  assert over_scim(world, key, "Users", "").0 == 200
  assert over_scim(world, second, "Users", "").0 == 200
  assert over_scim(world, "", "Users", "").0 == 401
  assert over_scim(world, id, "Users", "").0 == 401
  let one = "directory-keys/" <> id
  assert fixture.send(world, world.admin, Delete, one, None).0 == 204
  assert fixture.send(world, world.admin, Delete, one, None).0 == 404
  assert over_scim(world, key, "Users", "").0 == 401
  assert over_scim(world, second, "Users", "").0 == 200

  let #(_, body) =
    fixture.send(world, world.admin, Get, "sign-in-settings", None)
  assert string.contains(body, next) && !string.contains(body, second)
  let entries = log.after(world.database, before)
  assert !string.contains(string.inspect(entries), key)
  let by = audit.Person(world.admin_id)
  assert log.who(log.targeting(entries, "directory-key/" <> id))
    == [
      #("directory.key.added", by, None, audit.Done),
      #("directory.key.removed", by, None, audit.Done),
    ]
}

pub fn a_key_of_the_environment_keeps_working_test() -> Nil {
  use world <- fixture.world
  let scim =
    Scim(
      keys: [directory_settings.digest("of-the-environment")],
      issuer: "https://login.example",
      claim: "sub",
      groups: [#("staff", rights.Grant("team/staff", rights.Member))],
      allowed: [],
    )
  let world =
    World(..world, context: Context(..world.context, scim: Some(scim)))
  assert shown(world, "role_groups", decode.list(decode.string))
    == ["staff=team/staff:member"]
  assert shown(world, "configured_keys", decode.int) == 1
  assert save(world, world.admin, settings([], []), None).0 == 204
  assert shown(world, "role_groups", decode.list(decode.string)) == []
  assert over_scim(world, "of-the-environment", "Users", "").0 == 200
  // Back to the environment.
  assert save(world, world.admin, json.null(), None).0 == 204
  assert shown(world, "role_groups", decode.list(decode.string)) == []
  assert save(world, world.admin, json.null(), revision(world)).0 == 204
  assert revision(world) == None
  assert shown(world, "role_groups", decode.list(decode.string))
    == ["staff=team/staff:member"]
}

pub fn a_change_holds_at_once_for_the_directory_test() -> Nil {
  use world <- fixture.world
  let #(_, key) = new_key(world)
  let subject = api_session_support.fresh_subject()
  let group = support.fresh("staff")
  let user = add_user(world, key, subject)
  add_group(world, key, group, user)
  // The administrator is in the directory and in the group too.
  let own = add_user(world, key, world.subject)
  let admins = support.fresh("admins")
  add_group(world, key, admins, own)
  let assert Some(id) =
    fixture.person_id(world.database, "https://login.example", subject)
  let team = "team/" <> support.fresh("t")
  let holds = fn() {
    let assert Ok(scopes) =
      rights.scopes(
        rights.postgres(world.database),
        person: id,
        action: rights.Use,
      )
    scopes
  }
  let waits = fn() {
    let assert Ok(everybody) = people.everybody(world.context.people)
    list.any(everybody, fn(listed) {
      listed.person.id == id && listed.status == people.Waiting
    })
  }
  let before = holds()
  let gives = [string.uppercase(group) <> " = " <> team <> ":member"]
  assert save(world, world.admin, settings(gives, []), None).0 == 204
  assert list.contains(holds(), team)
  assert !waits()

  // Only the group of the administrator may work here: the other one waits.
  let only = settings([], [admins])
  assert save(world, world.admin, only, revision(world)).0 == 204
  assert holds() == before
  assert waits()
  assert fixture.status_of(world, world.admin.cookie) == 200
}

/// A mistyped name would shut out everybody and the one who typed it. The
/// emergency account may do it, and it still works when nobody else does.
pub fn a_mistyped_list_does_not_lock_the_door_for_good_test() -> Nil {
  use world <- fixture.world
  let #(_, key) = new_key(world)
  let _ = add_user(world, key, world.subject)
  let mistyped = settings([], ["stafff"])
  assert save(world, world.admin, mistyped, None)
    == #(409, "{\"error\":\"shuts_you_out\"}")
  assert revision(world) == None
  assert fixture.status_of(world, world.admin.cookie) == 200

  emergency_support.switch(world.context, True)
  let local = emergency_support.entered(world.context)
  assert save(world, local, mistyped, None).0 == 204
  assert fixture.status_of(world, world.admin.cookie) == 401
  let assert #(200, _) =
    fixture.send(world, local, Get, "sign-in-settings", None)
  let again = World(..world, admin: local)
  assert save(again, local, json.null(), revision(again)).0 == 204
  emergency_support.switch(world.context, False)
  // The directory lets back in whom it set aside. They sign in again.
  let assert Ok(everybody) = people.everybody(world.context.people)
  let assert Ok(admin) =
    list.find(everybody, fn(listed) { listed.person.id == world.admin_id })
  assert admin.status == people.MustSignIn
}

/// The directory says that they left, and an administrator let them in by hand.
/// Saving the settings makes the word of the directory count again, also without
/// a list of groups.
pub fn who_left_by_the_directory_does_not_shut_themselves_out_test() -> Nil {
  use world <- fixture.world
  let #(_, key) = new_key(world)
  let own = add_user(world, key, world.subject)
  let copy = directory.postgres(world.database)
  let assert Ok(_) =
    directory.replace_user(
      copy,
      id: own,
      user: directory.NewUser(world.subject, None, "Admin", False),
      subject: Some(world.subject),
    )
  assert save(world, world.admin, settings([], []), None)
    == #(409, "{\"error\":\"shuts_you_out\"}")
  assert revision(world) == None
  assert fixture.status_of(world, world.admin.cookie) == 200
}

/// Nobody but the people of the directory is set aside by a list, and new ones
/// of another provider wait for an administrator.
pub fn a_list_leaves_the_people_of_another_provider_to_administrators_test() -> Nil {
  use world <- fixture.world
  let #(_, key) = new_key(world)
  let own = add_user(world, key, world.subject)
  let admins = support.fresh("admins")
  add_group(world, key, admins, own)
  let assert #(200, _) =
    fixture.form(world, [#("admits_everybody", json.bool(True))])
    |> Some
    |> fixture.send(
      world,
      world.admin,
      Put,
      "sign-in-providers/" <> world.name,
      _,
    )
  assert save(world, world.admin, settings([], [admins]), None).0 == 204
  api_session_support.sign_in_failed(fixture.signs_in(world), "waiting")
  let assert Some(id) = fixture.partner_id(world)
  let body = json.object([#("admitted", json.bool(True))])
  let assert #(200, _) =
    fixture.send(
      world,
      world.admin,
      Put,
      "people/" <> id <> "/access",
      Some(body),
    )
  let assert Some(session) =
    api_session_support.session_of(fixture.signs_in(world))
  assert fixture.status_of(world, session) == 200
}

pub fn settings_that_say_nothing_clear_are_refused_test() -> Nil {
  use world <- fixture.world
  let refused = fn(settings, field) {
    assert save(world, world.admin, settings, None)
      == #(422, "{\"error\":\"invalid\",\"field\":\"" <> field <> "\"}")
  }
  refused(settings(["staff=team/x:owner"], []), "role_groups")
  refused(settings([], [" "]), "allowed_groups")
  refused(
    json.object([
      #("claim", json.string("two words")),
      #("role_groups", json.array([], json.string)),
      #("allowed_groups", json.array([], json.string)),
    ]),
    "claim",
  )
  assert save(world, world.admin, settings([], []), Some(1)).0 == 409
  assert save(world, world.admin, settings([], []), None).0 == 204
  assert save(world, world.admin, settings([], []), None).0 == 409
}
