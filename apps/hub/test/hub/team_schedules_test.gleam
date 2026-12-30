import gleam/http.{type Method, Delete, Get, Put}
import gleam/http/request
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/set
import hub/company_people
import hub/context.{type Context}
import hub/conversation_list_support
import hub/openapi
import hub/support
import people.{type Person}
import rights
import triggers
import wisp/simulate

pub fn team_schedules_only_show_the_members_own_schedules_of_that_team_test() -> Nil {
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
  let owned = schedule(context, ann, Some(first), "Ann's first team")
  let other = schedule(context, ann, Some(second), "Ann's second team")
  let personal = schedule(context, ann, None, "Ann's personal schedule")
  let private = schedule(context, bob, Some(first), "Bob's private schedule")
  let assert #(200, first_body) = schedules(context, ann, Some(first))
  let assert #(200, second_body) = schedules(context, ann, Some(second))
  assert ids(first_body) == [owned]
  assert ids(second_body) == [other]
  let unknown_team = #(404, "{\"error\":\"unknown_team\"}")
  assert schedules(context, bob, Some(second)) == unknown_team
  assert schedules(context, ann, Some("")) == unknown_team
  let assert #(200, legacy_body) = schedules(context, ann, None)
  assert set.from_list(ids(legacy_body))
    == set.from_list([owned, other, personal])
  assert action(context, ann, Get, "/runs", private, False) == unknown
  assert action(context, ann, Put, "/paused", private, True) == unknown
  assert action(context, ann, Put, "/paused", private, False) == unknown
  assert action(context, ann, Delete, "", private, False) == unknown
  let assert #(200, still_bobs) = schedules(context, bob, Some(first))
  assert ids(still_bobs) == [private]
}

const unknown = #(404, "{\"error\":\"unknown_trigger\"}")

fn schedule(
  context: Context,
  person: Person,
  team: Option(String),
  name: String,
) -> String {
  let assert Ok(id) =
    triggers.create(
      context.database,
      person_id: person.id,
      draft: triggers.draft(
        team,
        name,
        "Do something",
        None,
        triggers.event(triggers.standard, None),
        None,
        triggers.kept,
      ),
      now: 0,
    )
  id
}

fn schedules(
  context: Context,
  person: Person,
  team: Option(String),
) -> #(Int, String) {
  let get = simulate.request(Get, "/")
  let get = case team {
    None -> get
    Some(team) -> request.set_query(get, [#("team", team)])
  }
  conversation_list_support.call(context, person, Get, "triggers", [], get)
}

fn action(
  context: Context,
  person: Person,
  method: Method,
  suffix: String,
  id: String,
  paused: Bool,
) -> #(Int, String) {
  let request = simulate.request(method, "/")
  let request = case method {
    Put ->
      simulate.json_body(request, json.object([#("paused", json.bool(paused))]))
    _ -> request
  }
  conversation_list_support.call(
    context,
    person,
    method,
    "triggers/{id}" <> suffix,
    [id],
    request,
  )
}

fn ids(body: String) -> List(String) {
  let assert Some(items) =
    openapi.items(openapi.at(openapi.parse(body), ["triggers"]))
  list.map(items, fn(item) {
    let assert openapi.Text(id) = openapi.at(item, ["id"])
    id
  })
}
