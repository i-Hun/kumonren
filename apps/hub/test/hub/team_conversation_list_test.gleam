import gleam/http.{Get}
import gleam/http/request
import gleam/list
import gleam/option.{None, Some}
import gleam/set
import hub/company_people
import hub/context.{type Context}
import hub/conversation_list_support as lists
import hub/openapi
import hub/support
import people.{type Person}
import rights
import wisp/simulate

pub fn team_conversations_only_show_the_members_own_chats_with_that_team_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let ann = company_people.someone(database, "Ann")
  let bob = company_people.someone(database, "Bob")
  use admin <- company_people.with_administrator(database)
  let first = company_people.team_of(database, admin, ann.id)
  let second = company_people.team_of(database, admin, ann.id)
  let assert Ok(_) =
    rights.change_role(
      rights.postgres(database),
      scope: "team/" <> first,
      member: bob.id,
      role: Some(rights.Member),
      seen: 0,
      person: admin,
    )
  let owned = support.fresh("owned")
  let other_team = support.fresh("other")
  let personal = support.fresh("personal")
  let private = support.fresh("private")
  let _ = lists.say(context, ann, Some(first), owned, "First team")
  let _ = lists.say(context, ann, Some(second), other_team, "Second team")
  let _ = lists.say(context, ann, None, personal, "Personal")
  let _ = lists.say(context, bob, Some(first), private, "Bob's private chat")
  let assert #(200, first_body) = team_page(context, ann, first)
  let assert #(200, second_body) = team_page(context, ann, second)
  assert names(first_body) == [owned]
  assert names(second_body) == [other_team]
  assert team_page(context, bob, second)
    == #(404, "{\"error\":\"unknown_team\"}")
  assert team_page(context, ann, "team/" <> first)
    == #(404, "{\"error\":\"unknown_team\"}")
  let assert #(200, legacy_body) = lists.listed(context, ann, None)
  assert set.from_list(names(legacy_body))
    == set.from_list([personal, other_team, owned])
}

pub fn a_team_list_never_includes_the_local_users_unowned_legacy_chat_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let person = people.local_user
  use admin <- company_people.with_administrator(database)
  let team = company_people.team_of(database, admin, person.id)
  let legacy = support.fresh("legacy")
  let team_chat = support.fresh("owned")
  let _ = lists.say(context, person, None, legacy, "No rights owner")
  let _ = lists.say(context, person, Some(team), team_chat, "With a team agent")
  let assert #(200, scoped) = team_page(context, person, team)
  assert names(scoped) == [team_chat]
  let assert #(200, all) = lists.listed(context, person, None)
  assert list.contains(names(all), legacy)
}

fn team_page(context: Context, person: Person, team: String) -> #(Int, String) {
  let get = simulate.request(Get, "/") |> request.set_query([#("team", team)])
  lists.call(context, person, Get, "sessions", [], get)
}

fn names(body: String) -> List(String) {
  let assert Some(items) =
    openapi.items(openapi.at(openapi.parse(body), ["sessions"]))
  list.map(items, fn(item) {
    let assert openapi.Text(name) = openapi.at(item, ["name"])
    name
  })
}
