//// An operator of a company reads what an auditor reads, runs the technical
//// side of the installation and changes nobody's rights.

import gleam/http.{type Method, Delete, Get, Post, Put}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None}
import gleam/string
import hub/agent_support
import hub/api_session_support.{type Browser}
import hub/company_people
import hub/context.{type Context}
import hub/mcp/tools_support
import hub/support
import rights
import wisp/simulate

/// A company with an administrator, a team and somebody else.
type Company {
  Company(
    context: Context,
    admin: Browser,
    team: String,
    bob: Browser,
    id: String,
  )
}

fn with_company(run: fn(Company) -> Nil) -> Nil {
  use database <- support.with_database
  let #(context, admin, admin_id) =
    api_session_support.company(support.hub(database, None), "Admin")
  use <- company_people.appointed(database, admin_id)
  let zoe = company_people.someone(database, "Zoe").id
  let team = company_people.team_of(database, admin_id, zoe)
  let #(_, bob, id) = api_session_support.company(context, "Bob")
  run(Company(context:, admin:, team:, bob:, id:))
}

fn call(
  it: Company,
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
  let answer = api_session_support.answer(it.context, request)
  #(answer.status, simulate.read_body(answer))
}

fn name(it: Company, role: String, give: Bool) -> #(Int, String) {
  let path = "people/" <> it.id <> "/" <> role
  call(it, it.admin, Put, path, [#(role, json.bool(give))])
}

/// What only whoever runs the installation or decides about it may do.
fn technical(it: Company) -> List(#(Method, String, List(#(String, Json)))) {
  let text = json.string
  [
    #(Put, "mcp-servers/docs/on", [#("on", json.bool(True))]),
    #(Put, "mcp-servers/docs/key", [
      #("header", text("authorization")),
      #("value", text("x")),
    ]),
    #(Post, "agent-quarantine", [
      #("scope", text("team/" <> it.team)),
      #("name", text("none")),
      #("reason", text("b")),
      #("revision", json.int(0)),
    ]),
  ]
}

fn statuses(
  it: Company,
  calls: List(#(Method, String, List(#(String, Json)))),
) -> List(#(String, Int)) {
  list.map(calls, fn(one) {
    let #(method, path, body) = one
    #(path, call(it, it.bob, method, path, body).0)
  })
}

pub fn an_operator_runs_the_technical_side_test() -> Nil {
  use it <- with_company
  list.each(statuses(it, technical(it)), fn(one) {
    assert one.1 == 403 as one.0
  })
  let #(status, body) = name(it, "operator", True)
  assert status == 200
  assert string.contains(body, "\"operator\":true,\"auditor\":false")
  assert string.contains(
    call(it, it.bob, Get, "me", []).1,
    "\"administrator\":false,\"operator\":true,\"auditor\":false",
  )
  list.each(statuses(it, technical(it)), fn(one) {
    assert one.1 != 403 as one.0
  })
  list.each(["people", "audit", "approval-rules", "mcp-servers"], fn(path) {
    assert call(it, it.bob, Get, path, []).0 == 200 as path
  })
}

pub fn an_operator_changes_nobodys_rights_test() -> Nil {
  use it <- with_company
  let assert #(200, _) = name(it, "operator", True)
  let text = json.string
  let team = "teams/" <> it.team
  let assert Ok(before) = rights.current_roles(it.context.database)
  list.each(
    statuses(it, [
      #(Put, "people/" <> it.id <> "/auditor", [#("auditor", json.bool(True))]),
      #(Put, "people/" <> it.id <> "/operator", [
        #("operator", json.bool(False)),
      ]),
      #(Post, "teams", [#("team", text("team-of-an-operator"))]),
      #(Put, team <> "/members/" <> it.id, [
        #("role", text("lead")),
        #("seen", json.int(0)),
      ]),
      #(Put, "approval-rules", [
        #("tool", text("send")),
        #("approvers", json.array([it.id], text)),
      ]),
      #(Put, "sandbox-hosts", [#("hosts", json.array(["a.example"], text))]),
      #(Put, "limits/team/" <> it.team, [#("limit_micro", json.int(1))]),
    ]),
    fn(one) {
      assert one.1 >= 400 as one.0
    },
  )
  assert rights.current_roles(it.context.database) == Ok(before)
}

pub fn a_person_has_one_of_the_two_roles_of_the_company_test() -> Nil {
  use it <- with_company
  let assert #(200, _) = name(it, "auditor", True)
  let #(_, body) = name(it, "operator", True)
  assert string.contains(body, "\"operator\":true,\"auditor\":false")
  // Taking away the role that they do not have changes nothing.
  let #(_, body) = name(it, "auditor", False)
  assert string.contains(body, "\"operator\":true,\"auditor\":false")
  let #(_, body) = name(it, "operator", False)
  assert string.contains(body, "\"operator\":false,\"auditor\":false")
}

/// Reading a server from its address registers a client at its provider and
/// stays with an administrator.
pub fn an_operator_reads_no_server_from_its_address_test() -> Nil {
  use it <- with_company
  let assert #(200, _) = name(it, "operator", True)
  list.each(
    statuses(it, [
      #(Post, "mcp-server-drafts", [#("url", json.string("http://crm/mcp"))]),
      #(Post, "mcp-server-drafts/signed-in", []),
    ]),
    fn(one) {
      assert one.1 == 403 as one.0
    },
  )
}

pub fn the_operations_of_an_operator_succeed_test() -> Nil {
  use hub <- tools_support.hub(tools_support.Works)
  let #(context, admin, admin_id) =
    api_session_support.company(hub.context, "Admin")
  use <- company_people.appointed(hub.database, admin_id)
  let #(_, bob, id) = api_session_support.company(context, "Bob")
  let it = Company(context:, admin:, team: "", bob:, id:)
  let assert #(200, _) = name(it, "operator", True)
  let text = json.string
  let server = "mcp-servers/" <> hub.server <> "-operated"
  assert call(it, bob, Put, server, [
      #("text", text(tools_support.text("ask"))),
      #("teams", json.null()),
    ])
    == #(200, "{\"version\":1,\"new_version\":true}")
  assert call(it, bob, Put, server <> "/key", [
      #("header", text("authorization")),
      #("value", text("x")),
    ]).0
    == 204
  assert call(it, bob, Delete, server <> "/key", []).0 == 204
  assert call(it, bob, Put, server <> "/on", [#("on", json.bool(False))]).0
    == 200

  let agent = support.fresh("operated")
  agent_support.publish(hub.database, "company", agent, 1, "", "Help.")
  let quarantine = fn(path, revision) {
    call(it, bob, Post, "agent-quarantine" <> path, [
      #("scope", text("company")),
      #("name", text(agent)),
      #("reason", text("check")),
      #("revision", json.int(revision)),
    ]).0
  }
  assert quarantine("", 0) == 200
  assert quarantine("/release", 1) == 200

  let wiki = fn(enabled) {
    call(it, bob, Put, "wiki/settings", [
      #("of", text("installation")),
      #("enabled", json.bool(enabled)),
    ]).0
  }
  let #(_, before) = call(it, bob, Get, "wiki/settings", [])
  assert string.contains(before, "installation")
  assert wiki(False) == 204
  assert wiki(True) == 204
}
