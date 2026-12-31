//// An auditor of a company reads how it is managed and changes nothing of it,
//// and the role changes no right that a person had.

import audit
import gleam/http.{type Method, Get, Post, Put}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/action_log_support as log
import hub/api_session_support.{type Browser}
import hub/company_people
import hub/context.{type Context, Context}
import hub/key_support
import hub/support
import mattermost_rooms as rooms
import people
import rights
import wisp/simulate

/// A company with an administrator, a team, its member and somebody else.
type Company {
  Company(
    context: Context,
    admin: Browser,
    admin_id: String,
    team: String,
    bob: Browser,
    bob_id: String,
  )
}

fn with_company(run: fn(Company) -> Nil) -> Nil {
  use database <- support.with_database
  let #(context, admin, admin_id) =
    api_session_support.company(support.hub(database, None), "Admin")
  let context =
    Context(
      ..context,
      rooms: Some(rooms.mattermost("https://chat.example", "token")),
    )
  use <- company_people.appointed(database, admin_id)
  let zoe = company_people.someone(database, "Zoe").id
  let team = company_people.team_of(database, admin_id, zoe)
  let #(_, bob, bob_id) = api_session_support.company(context, "Bob")
  run(Company(context:, admin:, admin_id:, team:, bob:, bob_id:))
}

fn call(
  context: Context,
  browser: Browser,
  method: Method,
  path: String,
  body: List(#(String, Json)),
) -> #(Int, String) {
  let request =
    api_session_support.ask(browser, method, "/api/v1/" <> path)
    |> api_session_support.with_key(browser.form_key)
  let request = case method {
    Get -> request
    _ -> simulate.json_body(request, json.object(body))
  }
  let answer = api_session_support.answer(context, request)
  #(answer.status, simulate.read_body(answer))
}

fn audits(it: Company, auditor: Bool) -> #(Int, String) {
  let path = "people/" <> it.bob_id <> "/auditor"
  call(it.context, it.admin, Put, path, [#("auditor", json.bool(auditor))])
}

/// Where a person without any role gets less than an auditor.
fn reviewed(team: String) -> List(String) {
  [
    "people",
    "audit",
    "audit?team=" <> team,
    "approval-rules",
    "mcp-servers",
    "sandbox-hosts",
    "shared-chats",
    "teams/" <> team <> "/sandbox-hosts",
    "teams/" <> team <> "/members",
    "spend/report?scope=company",
    "spend/report?scope=team/" <> team,
  ]
}

pub fn an_auditor_reads_what_an_administrator_reads_test() -> Nil {
  use it <- with_company
  let read = fn(browser, path) { call(it.context, browser, Get, path, []) }
  let zoe = company_people.someone(it.context.database, "Zoe").id
  let key = key_support.key(it.context, zoe)
  list.each(reviewed(it.team), fn(path) {
    assert read(it.bob, path).0 >= 400 as path
  })
  assert !string.contains(read(it.bob, "keys").1, key.id)
  assert read(it.bob, "teams").1 == "{\"teams\":[],\"may_create\":false}"
  let assert "{\"may_change\":false,\"limits\":" <> _ = read(it.bob, "limits").1

  let #(status, body) = audits(it, True)
  assert status == 200
  assert string.contains(
    body,
    "\"administrator\":false,\"operator\":false,\"auditor\":true",
  )
  assert string.contains(
    read(it.bob, "me").1,
    "\"administrator\":false,\"operator\":false,\"auditor\":true",
  )
  list.each(reviewed(it.team), fn(path) {
    let #(status, body) = read(it.bob, path)
    assert status == 200 as { path <> ": " <> body }
    assert !string.contains(body, "\"may_change\":true") as path
  })
  let #(_, keys) = read(it.bob, "keys")
  assert string.contains(keys, "\"managed\":[],\"reviewed\":[")
  assert string.contains(keys, key.id)
  assert string.contains(read(it.bob, "teams").1, it.team)
  assert string.contains(read(it.bob, "teams").1, "\"may_create\":false")
  let #(_, limits) = read(it.bob, "limits")
  assert string.starts_with(limits, "{\"may_change\":false,")
  assert string.contains(limits, zoe)

  // It asks for an agent that is not there, and is not refused.
  let quarantine = "agent-quarantine?scope=team/" <> it.team <> "&name=none"
  assert read(it.bob, quarantine).0 == 404

  // What people write stays with them and with their team.
  assert read(it.bob, "teams/" <> it.team <> "/memories").0 == 404
  assert read(it.bob, "teams/" <> it.team <> "/board").0 == 404

  assert audits(it, False).0 == 200
  list.each(reviewed(it.team), fn(path) {
    assert read(it.bob, path).0 >= 400 as path
  })
}

/// What only an administrator changes, with a request that would do it.
fn changes(it: Company) -> List(#(Method, String, List(#(String, Json)))) {
  let person = "people/" <> it.admin_id
  let team = "teams/" <> it.team
  let text = json.string
  [
    #(Put, person <> "/access", [#("admitted", json.bool(False))]),
    #(Put, person <> "/auditor", [#("auditor", json.bool(False))]),
    #(Put, "people/" <> it.bob_id <> "/auditor", [#("auditor", json.bool(True))]),
    #(http.Delete, person <> "/content", []),
    #(Post, "teams", [#("team", text("team-of-an-auditor"))]),
    #(Put, team <> "/members/" <> it.bob_id, [
      #("role", text("lead")),
      #("seen", json.int(0)),
    ]),
    #(Put, "sandbox-hosts", [#("hosts", json.array(["a.example"], text))]),
    #(http.Delete, "sandbox-hosts", []),
    #(Put, team <> "/sandbox-hosts", [
      #("hosts", json.array(["a.example"], text)),
    ]),
    #(Put, "limits/team/" <> it.team, [#("limit_micro", json.int(1))]),
    #(Put, "approval-rules", [
      #("tool", text("send")),
      #("approvers", json.array([it.bob_id], text)),
    ]),
    #(Post, "policy-preview", []),
    #(Put, "shared-chats", [#("enabled", json.bool(True))]),
    #(Put, "mcp-servers/docs/on", [#("on", json.bool(True))]),
    #(Put, "mcp-servers/docs/key", [
      #("header", text("authorization")),
      #("value", text("x")),
    ]),
    #(Post, "agent-quarantine", [
      #("scope", text("company")),
      #("name", text("a")),
      #("reason", text("b")),
      #("revision", json.int(0)),
    ]),
    #(Post, team <> "/keys", [
      #("name", text("k")),
      #("days", json.int(1)),
      #("limit_micro", json.int(1)),
    ]),
  ]
}

pub fn an_auditor_changes_nothing_test() -> Nil {
  use it <- with_company
  let database = it.context.database
  let try = fn() {
    list.map(changes(it), fn(change) {
      let #(method, path, body) = change
      #(path, call(it.context, it.bob, method, path, body))
    })
  }
  let before = try()
  let assert Ok(roles) = rights.current_roles(database)
  assert audits(it, True).0 == 200
  // The role opens none of them.
  let after = try()
  assert after == before
  list.each(after, fn(one) {
    assert one.1.0 >= 400 as one.0
  })
  let assert Ok(now) = rights.current_roles(database)
  assert list.filter(now, fn(role) { role.1 != it.bob_id }) == roles
}

pub fn the_role_is_recorded_and_takes_no_other_right_test() -> Nil {
  use it <- with_company
  let database = it.context.database
  let assert Ok(_) =
    rights.change_role(
      rights.postgres(database),
      scope: "team/" <> it.team,
      member: it.bob_id,
      role: Some(rights.Lead),
      seen: 0,
      person: it.admin_id,
    )
  let start = log.mark(database)
  let first = audits(it, True)
  // A repeat changes and records nothing.
  assert audits(it, True) == first
  let members = "teams/" <> it.team <> "/members"
  let #(_, body) = call(it.context, it.bob, Get, members, [])
  assert string.contains(body, "\"may_change\":true")
  assert audits(it, False).0 == 200
  assert log.after(database, start)
    |> log.targeting("company")
    |> log.who
    |> list.filter(fn(entry) { entry.0 == "role.changed" })
    == [
      #("role.changed", audit.Person(it.admin_id), None, audit.Done),
      #("role.changed", audit.Person(it.admin_id), None, audit.Done),
    ]
}

pub fn an_administrator_and_the_local_user_are_no_auditors_test() -> Nil {
  use it <- with_company
  let put = fn(id) {
    call(it.context, it.admin, Put, "people/" <> id <> "/auditor", [
      #("auditor", json.bool(True)),
    ])
  }
  assert put(it.admin_id) == #(409, "{\"error\":\"is_administrator\"}")
  assert put(people.local_user.id) == #(409, "{\"error\":\"local_user\"}")
  let waiting = company_people.waiting(it.context.database, "Eve").id
  assert put(waiting) == #(422, "{\"error\":\"person_not_active\"}")
  let assert Ok(roles) = rights.current_roles(it.context.database)
  assert !list.any(roles, fn(role) { role.1 == waiting })
}
