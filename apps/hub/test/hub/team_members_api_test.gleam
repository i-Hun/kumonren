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
  use db <- support.with_database
  use admin <- company_people.with_administrator(db)
  let #(ctx, lead, id) = session.company(support.hub(db, None), "Lena Lead")
  let #(_, member, other) = session.company(ctx, "Mike Member")
  let team = company_people.team_of(db, admin, other)
  company_people.lead(db, admin, team, id)
  run(ctx, team, Signed(lead, id), Signed(member, other))
}

fn members(team: String) -> String {
  teams <> "/" <> team <> "/members"
}

fn get(ctx: Context, who: Signed, path: String) -> #(Int, String) {
  let answer = session.answer(ctx, session.ask(who.browser, Get, path))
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
  ctx: Context,
  who: Signed,
  team: String,
  member: String,
  seen: Int,
  role: Json,
) -> #(Int, String) {
  let body = json.object([#("role", role), #("seen", json.int(seen))])
  change(who, team, member, body)
  |> session.with_key(who.browser.form_key)
  |> support.send(ctx, _)
}

fn may(
  ctx: Context,
  person: String,
  team: String,
  action: rights.Action,
) -> Result(Nil, rights.Refusal) {
  rights.check(
    rights.postgres(ctx.db),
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
  use ctx, team, lead, _ <- with_team
  let newcomer = company_people.someone(ctx.db, "Nina New").id
  let path = members(team)
  let assert #(200, index) = get(ctx, lead, teams)
  assert string.contains(index, team)
  assert string.contains(index, "\"may_create\":false")
  let assert #(200, roster) = get(ctx, lead, path)
  assert string.contains(roster, "Mike Member")
  let assert Ok(#(_, name, 0)) =
    list.find(listed(roster, "candidates"), fn(p) { p.0 == newcomer })
  assert give(ctx, lead, team, newcomer, 0, json.string("member")) == #(204, "")
  assert may(ctx, newcomer, team, rights.Write) == Ok(Nil)
  let assert #(200, roster) = get(ctx, lead, path)
  assert list.contains(listed(roster, "members"), #(newcomer, name, 1))
  assert give(ctx, lead, team, newcomer, 1, json.string("lead")) == #(204, "")
  assert may(ctx, newcomer, team, rights.Publish) == Ok(Nil)
  assert give(ctx, lead, team, newcomer, 2, json.null()) == #(204, "")
  assert may(ctx, newcomer, team, rights.Use) == Error(rights.NotFound)
  let assert #(200, roster) = get(ctx, lead, path)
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
    |> list.filter(fn(entry) { entry.1 == name })
    |> list.map(fn(entry) {
      assert string.starts_with(entry.0, "Lena Lead")
      entry.2
    })
  assert roles == [Some("member"), Some("lead"), None]
}

pub fn a_member_and_an_outsider_cannot_manage_test() -> Nil {
  use ctx, team, _, member <- with_team
  let #(_, browser, id) = session.company(ctx, "Olga Outside")
  use who <- list.each([member, Signed(browser, id)])
  let unknown = get(ctx, who, members("no-such-team"))
  assert unknown == #(404, "{\"error\":\"unknown_team\"}")
  assert get(ctx, who, members(team)) == unknown
  assert get(ctx, who, members("Not%20A%20Team")) == unknown
  assert give(ctx, who, team, id, 0, json.string("lead")) == unknown
  assert give(ctx, who, "no-such-team", id, 0, json.string("lead")) == unknown
  assert may(ctx, id, team, rights.Use) == Error(rights.NotFound)
  let assert #(200, index) = get(ctx, who, teams)
  assert !string.contains(index, team)
  assert string.contains(index, "\"may_create\":false")
  let request = create(who, support.fresh("t"))
  assert support.send(ctx, session.with_key(request, who.browser.form_key))
    == unknown
}

pub fn access_to_a_team_is_recorded_test() -> Nil {
  use ctx, team, lead, member <- with_team
  let mark = log.mark(ctx.db)
  let assert #(200, _) = get(ctx, lead, members(team))
  let assert #(404, _) = get(ctx, member, members(team))
  let assert #(404, _) =
    give(ctx, member, team, member.id, 1, json.string("lead"))
  let entries =
    log.after(ctx.db, mark)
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
  use ctx, team, lead, member <- with_team
  assert give(ctx, lead, team, member.id, 1, json.string("lead")) == #(204, "")
  assert give(ctx, lead, team, member.id, 1, json.null())
    == #(409, "{\"error\":\"role_changed\"}")
  assert may(ctx, member.id, team, rights.Publish) == Ok(Nil)
}

fn refused_keys(ctx: Context, request: Request) -> Nil {
  let refused = #(403, "{\"error\":\"invalid_form_key\"}")
  assert support.send(ctx, request) == refused
  assert support.send(ctx, session.with_key(request, "wrong")) == refused
}

pub fn a_missing_key_or_revoked_session_cannot_remove_a_member_test() -> Nil {
  use ctx, team, lead, member <- with_team
  let body = json.object([#("role", json.null()), #("seen", json.int(1))])
  let remove = change(lead, team, member.id, body)
  refused_keys(ctx, remove)
  assert may(ctx, member.id, team, rights.Use) == Ok(Nil)
  let sign_out = session.ask(lead.browser, Delete, "/api/v1/browser-session")
  let key = lead.browser.form_key
  assert support.send(ctx, session.with_key(sign_out, key)) == #(204, "")
  let anonymous = support.send(ctx, simulate.request(Get, teams))
  assert anonymous == #(401, "{\"error\":\"unauthorized\"}")
  assert get(ctx, lead, teams) == anonymous
  assert support.send(ctx, session.with_key(remove, key)) == anonymous
  assert may(ctx, member.id, team, rights.Use) == Ok(Nil)
}

pub fn a_broken_request_changes_nothing_test() -> Nil {
  use ctx, team, lead, member <- with_team
  use fields <- list.each([
    [],
    [#("role", json.null())],
    [#("role", json.null()), #("seen", json.string("x"))],
    [#("role", json.string("owner")), #("seen", json.int(1))],
  ])
  let request = change(lead, team, member.id, json.object(fields))
  assert support.send(ctx, session.with_key(request, lead.browser.form_key))
    == #(422, "{\"error\":\"invalid_body\"}")
  assert may(ctx, member.id, team, rights.Use) == Ok(Nil)
}

pub fn a_disabled_or_unknown_person_gets_no_role_test() -> Nil {
  use ctx, team, lead, _ <- with_team
  let gone = company_people.someone(ctx.db, "Gina Gone").id
  let assert Ok(Nil) =
    people.disable(ctx.people, person_id: gone, by: audit.Installation)
  let assert #(200, roster) = get(ctx, lead, members(team))
  assert !string.contains(roster, gone)
  let nobody = support.fresh("nobody")
  list.each([gone, nobody], fn(id) {
    assert give(ctx, lead, team, id, 0, json.string("member"))
      == #(422, "{\"error\":\"person_not_active\"}")
    assert may(ctx, id, team, rights.Use) == Error(rights.NotFound)
  })
  let assert Ok(changes) =
    rights.list_roles(
      rights.postgres(ctx.db),
      scope: "team/" <> team,
      person: lead.id,
    )
  assert !list.any(changes, fn(change) {
    change.member == gone || change.member == nobody
  })
}

pub fn names_are_json_data_not_html_test() -> Nil {
  use ctx, team, lead, _ <- with_team
  let text = "<script>alert(\"x\")</script>"
  let id = company_people.someone(ctx.db, text).id
  let assert #(200, before) = get(ctx, lead, members(team))
  let assert Ok(#(_, name, 0)) =
    list.find(listed(before, "candidates"), fn(p) { p.0 == id })
  assert string.starts_with(name, text)
  assert give(ctx, lead, team, id, 0, json.string("member")) == #(204, "")
  let assert #(200, after) = get(ctx, lead, members(team))
  assert list.contains(listed(after, "members"), #(id, name, 1))
}

pub fn an_administrator_creates_a_team_test() -> Nil {
  use db <- support.with_database
  let #(ctx, browser, id) = session.company(support.hub(db, None), "Ada Admin")
  let admin = Signed(browser, id)
  let store = rights.postgres(db)
  let assert Ok(_) = rights.first_administrator(store, person: id)
  let team = support.fresh("web")
  let assert #(200, index) = get(ctx, admin, teams)
  assert string.contains(index, "\"may_create\":true")
  let request = create(admin, team)
  refused_keys(ctx, request)
  let assert #(404, _) = get(ctx, admin, members(team))
  let assert #(201, _) =
    support.send(ctx, session.with_key(request, browser.form_key))
  let assert #(200, roster) = get(ctx, admin, members(team))
  assert listed(roster, "members") == []
  // They manage it without seeing into it.
  assert may(ctx, id, team, rights.Use) == Error(rights.NotFound)
  let assert #(200, index) = get(ctx, admin, teams)
  assert string.contains(index, team)
  let invalid =
    create(admin, "Not A Team") |> session.with_key(browser.form_key)
  let assert #(422, _) = support.send(ctx, invalid)
  let assert Ok(Nil) =
    rights.remove_person(store, member: id, by: "installation")
  Nil
}
