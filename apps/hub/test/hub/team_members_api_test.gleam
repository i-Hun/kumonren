//// Team roles through the public API, with the browser sessions of a company.

import audit
import gleam/dynamic/decode
import gleam/http.{Delete, Get, Post, Put}
import gleam/http/response
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/action_log_support as log
import hub/api_session_support.{type Browser} as session
import hub/company_people
import hub/context.{type Context}
import hub/support
import people
import rights
import wisp.{type Request}
import wisp/simulate

const teams = "/api/v1/teams"

type Signed {
  Signed(browser: Browser, id: String)
}

/// A team with a lead and a member, made by an administrator.
fn with_team(run: fn(Context, String, Signed, Signed) -> Nil) -> Nil {
  use database <- support.with_database
  use admin <- company_people.with_administrator(database)
  let #(context, lead, id) =
    session.company(support.hub(database, None), support.fresh("Lena Lead"))
  let #(_, member, other) = session.company(context, "Mike Member")
  let team = company_people.team_of(database, admin, other)
  company_people.lead(database, admin, team, id)
  run(context, team, Signed(lead, id), Signed(member, other))
}

fn members(team: String) -> String {
  teams <> "/" <> team <> "/members"
}

fn get(context: Context, who: Signed, path: String) -> #(Int, String) {
  let answer = session.answer(context, session.ask(who.browser, Get, path))
  assert response.get_header(answer, "cache-control") == Ok("no-store")
  let assert Ok(kind) = response.get_header(answer, "content-type")
  assert string.starts_with(kind, "application/json")
  #(answer.status, simulate.read_body(answer))
}

fn create(who: Signed, team: String) -> Request {
  session.ask(who.browser, Post, teams)
  |> simulate.json_body(json.object([#("team", json.string(team))]))
}

fn change(who: Signed, team: String, member: String, body: Json) -> Request {
  session.ask(who.browser, Put, members(team) <> "/" <> member)
  |> simulate.json_body(body)
}

fn give(
  context: Context,
  who: Signed,
  team: String,
  member: String,
  seen: Int,
  role: Json,
) -> #(Int, String) {
  let body = json.object([#("role", role), #("seen", json.int(seen))])
  change(who, team, member, body)
  |> session.with_key(who.browser.form_key)
  |> support.send(context, _)
}

fn may(
  context: Context,
  person: String,
  team: String,
  action: rights.Action,
) -> Result(Nil, rights.Refusal) {
  rights.check(
    rights.postgres(context.database),
    person:,
    action:,
    scope: "team/" <> team,
  )
}

fn listed(body: String, group: String) -> List(#(String, String, Int)) {
  let entry = {
    use id <- decode.field("id", decode.string)
    use name <- decode.field("name", decode.string)
    use seen <- decode.field("seen", decode.int)
    decode.success(#(id, name, seen))
  }
  let assert Ok(people) =
    json.parse(body, decode.at([group], decode.list(entry)))
  people
}

pub fn a_lead_manages_a_role_test() -> Nil {
  use context, team, lead, _ <- with_team
  let plain = support.fresh("Nina New")
  let newcomer = company_people.someone(context.database, plain).id
  let path = members(team)
  let assert #(200, index) = get(context, lead, teams)
  assert string.contains(index, team)
  assert string.contains(index, "\"may_create\":false")
  let assert #(200, roster) = get(context, lead, path)
  assert string.contains(roster, "Mike Member")
  let assert Ok(#(_, name, 0)) =
    list.find(listed(roster, "candidates"), fn(p) { p.0 == newcomer })
  assert name == plain <> " (" <> string.slice(newcomer, 0, 8) <> ")"
  assert give(context, lead, team, newcomer, 0, json.string("member"))
    == #(204, "")
  assert may(context, newcomer, team, rights.Write) == Ok(Nil)
  let assert #(200, roster) = get(context, lead, path)
  assert list.contains(listed(roster, "members"), #(newcomer, name, 1))
  assert give(context, lead, team, newcomer, 1, json.string("lead"))
    == #(204, "")
  assert may(context, newcomer, team, rights.Publish) == Ok(Nil)
  assert give(context, lead, team, newcomer, 2, json.null()) == #(204, "")
  assert may(context, newcomer, team, rights.Use) == Error(rights.NotFound)
  let assert #(200, roster) = get(context, lead, path)
  // A removed person can be added again with the last change shown.
  assert list.contains(listed(roster, "candidates"), #(newcomer, name, 3))
  let change = {
    use by <- decode.field("by", decode.string)
    use member <- decode.field("member", decode.string)
    use role <- decode.field("role", decode.optional(decode.string))
    decode.success(#(by, member, role))
  }
  let assert Ok(history) =
    json.parse(roster, decode.at(["history"], decode.list(change)))
  let roles =
    history
    |> list.filter(fn(entry) { entry.1 == plain })
    |> list.map(fn(entry) {
      assert string.starts_with(entry.0, "Lena Lead")
      assert !string.contains(entry.0, " (")
      entry.2
    })
  assert roles == [Some("member"), Some("lead"), None]
}

pub fn history_distinguishes_a_person_from_the_installation_test() -> Nil {
  use context, team, lead, member <- with_team
  let #(_, browser, id) = session.company(context, "installation")
  assert give(context, lead, team, id, 0, json.string("lead")) == #(204, "")
  assert give(context, Signed(browser, id), team, member.id, 1, json.null())
    == #(204, "")
  let assert Ok(Nil) =
    rights.remove_person(
      rights.postgres(context.database),
      member: id,
      by: "installation",
    )
  let assert #(200, roster) = get(context, lead, members(team))
  let removed = {
    use by <- decode.field("by", decode.string)
    use person <- decode.field("by_person", decode.bool)
    use role <- decode.field("role", decode.optional(decode.string))
    decode.success(#(by, person, role))
  }
  let assert Ok(history) =
    json.parse(roster, decode.at(["history"], decode.list(removed)))
  assert list.contains(history, #("installation", False, None))
  assert list.any(history, fn(change) {
    change.1 && change.2 == None && string.starts_with(change.0, "installation")
  })
}

pub fn a_member_learns_the_names_of_the_team_test() -> Nil {
  use context, team, lead, member <- with_team
  let path = teams <> "/" <> team <> "/people"
  let name = support.fresh("Same Name")
  let first = company_people.someone(context.database, name).id
  let second =
    company_people.someone(context.database, string.uppercase(name)).id
  let alone = support.fresh("Nina New")
  let left = company_people.someone(context.database, alone).id
  // An outsider with the same name must not change what this team sees.
  let _ = company_people.someone(context.database, alone)
  let given = fn(id, seen, role) {
    assert give(context, lead, team, id, seen, role) == #(204, "")
  }
  list.each([first, second, left], given(_, 0, json.string("member")))
  given(left, 1, json.null())
  let colleague = {
    use id <- decode.field("id", decode.string)
    use name <- decode.field("name", decode.string)
    use current <- decode.field("current", decode.bool)
    decode.success(#(id, #(name, current)))
  }
  let assert #(200, body) = get(context, member, path)
  let assert Ok(found) =
    json.parse(body, decode.at(["people"], decode.list(colleague)))
  assert list.length(found) == 5
  // Somebody who left is named and can no longer be chosen.
  assert list.key_find(found, left) == Ok(#(alone, False))
  // Two people with one name are told apart.
  let told = fn(name, id) { name <> " (" <> string.slice(id, 0, 8) <> ")" }
  assert list.key_find(found, first) == Ok(#(told(name, first), True))
  assert list.key_find(found, second)
    == Ok(#(told(string.uppercase(name), second), True))
  let assert #(200, roster) = get(context, lead, members(team))
  let changed = decode.at(["member"], decode.string)
  let assert Ok(history) =
    json.parse(roster, decode.at(["history"], decode.list(changed)))
  assert list.contains(history, told(name, first))
  assert list.contains(history, told(string.uppercase(name), second))
  // Neither somebody of another team nor the one who left reads them.
  let #(_, browser, id) = session.company(context, "Olga Outside")
  assert get(context, Signed(browser, id), path)
    == #(404, "{\"error\":\"unknown_team\"}")
}

pub fn a_member_and_an_outsider_cannot_manage_test() -> Nil {
  use context, team, _, member <- with_team
  let #(_, browser, id) = session.company(context, "Olga Outside")
  use who <- list.each([member, Signed(browser, id)])
  let unknown = get(context, who, members("no-such-team"))
  assert unknown == #(404, "{\"error\":\"unknown_team\"}")
  assert get(context, who, members(team)) == unknown
  assert get(context, who, members("Not%20A%20Team")) == unknown
  assert give(context, who, team, id, 0, json.string("lead")) == unknown
  assert give(context, who, "no-such-team", id, 0, json.string("lead"))
    == unknown
  assert may(context, id, team, rights.Use) == Error(rights.NotFound)
  let assert #(200, index) = get(context, who, teams)
  assert !string.contains(index, team)
  assert string.contains(index, "\"may_create\":false")
  let request = create(who, support.fresh("t"))
  assert support.send(context, session.with_key(request, who.browser.form_key))
    == unknown
}

pub fn access_to_a_team_is_recorded_test() -> Nil {
  use context, team, lead, member <- with_team
  let mark = log.mark(context.database)
  let assert #(200, _) = get(context, lead, members(team))
  let assert #(404, _) = get(context, member, members(team))
  let assert #(404, _) =
    give(context, member, team, member.id, 1, json.string("lead"))
  let entries =
    log.after(context.database, mark)
    |> list.map(fn(entry: audit.RecordedAction) {
      let action = entry.action
      #(action.actor, action.name, action.target, action.outcome)
    })
  let by_member = audit.Person(member.id)
  assert entries
    == [
      #(audit.Person(lead.id), "team.read", "team/" <> team, audit.Allowed),
      #(by_member, "team.read", "team", audit.Denied),
      #(by_member, "role.changed", "team", audit.Denied),
    ]
}

pub fn a_stale_role_changes_nothing_test() -> Nil {
  use context, team, lead, member <- with_team
  assert give(context, lead, team, member.id, 1, json.string("lead"))
    == #(204, "")
  assert give(context, lead, team, member.id, 1, json.null())
    == #(409, "{\"error\":\"role_changed\"}")
  assert may(context, member.id, team, rights.Publish) == Ok(Nil)
}

fn refused_keys(context: Context, request: Request) -> Nil {
  let refused = #(403, "{\"error\":\"invalid_form_key\"}")
  assert support.send(context, request) == refused
  assert support.send(context, session.with_key(request, "wrong")) == refused
}

pub fn a_missing_key_or_revoked_session_cannot_remove_a_member_test() -> Nil {
  use context, team, lead, member <- with_team
  let body = json.object([#("role", json.null()), #("seen", json.int(1))])
  let remove = change(lead, team, member.id, body)
  refused_keys(context, remove)
  assert may(context, member.id, team, rights.Use) == Ok(Nil)
  let sign_out = session.ask(lead.browser, Delete, "/api/v1/browser-session")
  let key = lead.browser.form_key
  assert support.send(context, session.with_key(sign_out, key)) == #(204, "")
  let anonymous = support.send(context, simulate.request(Get, teams))
  assert anonymous == #(401, "{\"error\":\"unauthorized\"}")
  assert get(context, lead, teams) == anonymous
  assert support.send(context, session.with_key(remove, key)) == anonymous
  assert may(context, member.id, team, rights.Use) == Ok(Nil)
}

pub fn a_broken_request_changes_nothing_test() -> Nil {
  use context, team, lead, member <- with_team
  use fields <- list.each([
    [],
    [#("role", json.null())],
    [#("role", json.null()), #("seen", json.string("x"))],
    [#("role", json.string("owner")), #("seen", json.int(1))],
  ])
  let request = change(lead, team, member.id, json.object(fields))
  assert support.send(context, session.with_key(request, lead.browser.form_key))
    == #(422, "{\"error\":\"invalid_body\"}")
  assert may(context, member.id, team, rights.Use) == Ok(Nil)
}

pub fn a_disabled_or_unknown_person_gets_no_role_test() -> Nil {
  use context, team, lead, _ <- with_team
  let gone = company_people.someone(context.database, "Gina Gone").id
  let assert Ok(Nil) =
    people.disable(context.people, person_id: gone, by: audit.Installation)
  let assert #(200, roster) = get(context, lead, members(team))
  assert !string.contains(roster, gone)
  let nobody = support.fresh("nobody")
  list.each([gone, nobody], fn(id) {
    assert give(context, lead, team, id, 0, json.string("member"))
      == #(422, "{\"error\":\"person_not_active\"}")
    assert may(context, id, team, rights.Use) == Error(rights.NotFound)
  })
  let assert Ok(changes) =
    rights.list_roles(
      rights.postgres(context.database),
      scope: "team/" <> team,
      person: lead.id,
    )
  assert !list.any(changes, fn(change) {
    change.member == gone || change.member == nobody
  })
}

pub fn names_are_json_data_not_html_test() -> Nil {
  use context, team, lead, _ <- with_team
  let text = "<script>alert(\"x\")</script>"
  let id = company_people.someone(context.database, text).id
  let assert #(200, before) = get(context, lead, members(team))
  let assert Ok(#(_, name, 0)) =
    list.find(listed(before, "candidates"), fn(p) { p.0 == id })
  assert string.starts_with(name, text)
  assert give(context, lead, team, id, 0, json.string("member")) == #(204, "")
  let assert #(200, after) = get(context, lead, members(team))
  assert list.contains(listed(after, "members"), #(id, name, 1))
}

pub fn an_administrator_creates_a_team_test() -> Nil {
  use database <- support.with_database
  let #(context, browser, id) =
    session.company(support.hub(database, None), "Ada Admin")
  let admin = Signed(browser, id)
  let store = rights.postgres(database)
  let assert Ok(_) = rights.first_administrator(store, person: id)
  let team = support.fresh("web")
  let assert #(200, index) = get(context, admin, teams)
  assert string.contains(index, "\"may_create\":true")
  let request = create(admin, team)
  refused_keys(context, request)
  let assert #(404, _) = get(context, admin, members(team))
  let assert #(201, _) =
    support.send(context, session.with_key(request, browser.form_key))
  let assert #(200, roster) = get(context, admin, members(team))
  assert listed(roster, "members") == []
  // They manage it without seeing into it.
  assert may(context, id, team, rights.Use) == Error(rights.NotFound)
  let assert #(200, index) = get(context, admin, teams)
  assert string.contains(index, team)
  let invalid =
    create(admin, "Not A Team") |> session.with_key(browser.form_key)
  let assert #(422, _) = support.send(context, invalid)
  let assert Ok(Nil) =
    rights.remove_person(store, member: id, by: "installation")
  Nil
}
