//// A person's own MCP servers through the public API: whose they are, which
//// addresses are taken, and who may add one.

import gleam/http.{Get, Put}
import gleam/json
import gleam/option.{None, Some}
import gleam/string
import hub/api_session_support.{type Browser}
import hub/company_people
import hub/context.{type Context, Context, McpTools}
import hub/mcp/own_held
import hub/mcp/private_authority_test as certified
import hub/mcp/tools_support.{Works}
import hub/own_servers
import hub/router
import mcp_hub
import wisp
import wisp/simulate

const path = "/api/v1/own-tool-servers"

fn send(
  context: Context,
  who: Browser,
  method: http.Method,
  path: String,
  body: List(#(String, json.Json)),
) -> #(Int, String) {
  let request =
    api_session_support.ask(who, method, path)
    |> api_session_support.with_key(who.form_key)
  let request = case body {
    [] -> request
    _ -> simulate.json_body(request, json.object(body))
  }
  let answer: wisp.Response = router.handle(request, context)
  #(answer.status, simulate.read_body(answer))
}

/// The hub of the test, with these hosts for who is no administrator.
fn listing(context: Context, hosts: List(String)) -> Context {
  let assert Some(mcp) = context.mcp
  let own = own_servers.Policy(hosts)
  Context(..context, mcp: Some(McpTools(..mcp, own:)))
}

pub fn a_person_adds_a_server_of_their_own_test() -> Nil {
  use hub <- tools_support.hub(Works)
  use directory <- certified.with_certificates
  let url = certified.address("localhost", certified.serve(directory))
  let #(context, bo, id) = api_session_support.company(hub.context, "Bo")
  let context = certified.trusting(context, directory)
  let context = listing(context, ["localhost"])
  let name = own_servers.name("notes", id)
  let add = fn() {
    send(context, bo, Put, path <> "/notes", [#("url", json.string(url))])
  }
  assert add() == #(200, "{\"name\":\"" <> name <> "\"}")
  let listed = fn(who) {
    let assert #(200, shown) = send(context, who, Get, path, [])
    shown
  }
  let shown = listed(bo)
  assert string.contains(shown, "\"name\":\"" <> name <> "\"")
  assert string.contains(shown, "\"url\":\"" <> url <> "\"")
  assert string.contains(shown, "\"hosts\":[\"localhost\"]")
  assert string.contains(shown, "\"on\":true")
  // Nobody else sees it, and nobody else switches it.
  let #(_, colleague, _) = api_session_support.company(hub.context, "Cy")
  assert !string.contains(listed(colleague), name)
  let switch = fn(context, who, on) {
    send(context, who, Put, path <> "/" <> name <> "/on", [
      #("on", json.bool(on)),
    ]).0
  }
  assert switch(context, colleague, False) == 404
  assert switch(context, bo, False) == 200
  assert string.contains(listed(bo), "\"on\":false")
  // A host that left the list stays switched off.
  assert switch(listing(context, ["other.example"]), bo, True) == 422
  assert switch(context, bo, True) == 200
  assert string.contains(listed(bo), "\"on\":true")
}

pub fn only_a_listed_https_host_is_taken_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let #(context, bo, _) = api_session_support.company(hub.context, "Bo")
  let add = fn(context, url) {
    send(context, bo, Put, path <> "/notes", [#("url", json.string(url))])
  }
  let some = listing(context, ["tools.example"])
  let refused = #(422, "{\"error\":\"invalid_url\"}")
  assert add(some, "http://tools.example/mcp") == refused
  assert add(some, "https://other.example/mcp") == refused
  assert add(some, "https://tools.example.other/mcp") == refused
  assert add(some, "https://127.0.0.1/mcp") == refused
  // Nothing listed: only administrators add.
  assert add(listing(context, []), "https://tools.example/mcp").0 == 403
  assert send(context, bo, Get, path, []).1
    == "{\"configured\":true,\"allowed\":false,\"hosts\":[],\"servers\":[]}"
}

pub fn an_administrator_is_held_to_no_list_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let #(context, ada, admin) = api_session_support.company(hub.context, "Ada")
  use <- company_people.appointed(hub.database, admin)
  assert string.contains(
    send(listing(context, []), ada, Get, path, []).1,
    "\"allowed\":true,\"hosts\":[]",
  )
}

pub fn the_name_and_the_setting_test() -> Nil {
  let mine = own_servers.name("notes", "ada")
  assert string.starts_with(mine, "notes-")
  assert own_servers.name(mine, "ada") == mine
  assert own_servers.name("notes", "bo") != mine
  assert own_servers.read(None) == Ok(own_servers.Policy([]))
  assert own_servers.read(Some(" Git.Corp, mcp.example.com,"))
    == Ok(own_servers.Policy(["git.corp", "mcp.example.com"]))
  assert own_servers.read(Some("https://git.corp"))
    == Error(own_servers.BadSetting)
  let listed = own_servers.listed(own_servers.Policy(["git.corp"]), _)
  assert listed("https://GIT.corp:8443/mcp")
  assert !listed("https://user@git.corp/mcp")
  assert !listed("https://git.corp.example/mcp")
}

/// The list holds for each call, not only for the adding.
pub fn a_server_is_not_called_once_its_host_left_the_list_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let #(context, _, bo) = api_session_support.company(hub.context, "Bo")
  let #(_, _, ada) = api_session_support.company(hub.context, "Ada")
  use <- company_people.appointed(hub.database, ada)
  let assert Some(mcp) = context.mcp
  let body =
    tools_support.text("ask")
    |> string.replace("http://crm/mcp", "https://git.corp/mcp")
  let publish = fn(person) {
    let assert Ok(_) =
      mcp_hub.publish_server(
        mcp.catalog,
        scope: "personal/" <> person,
        name: own_servers.name(hub.server, person),
        body:,
        person:,
      )
    own_servers.name(hub.server, person) <> "/find"
  }
  let mine = publish(bo)
  let hers = publish(ada)
  let held = fn(hosts, person, reference) {
    own_held.check(listing(context, hosts), mcp.keys, person, reference)
  }
  assert held(["git.corp"], bo, mine) == Ok(True)
  assert held([], bo, mine) == Ok(False)
  assert held(["other.corp"], bo, mine) == Ok(False)
  // An administrator is held to no list, and a company server to none.
  assert held([], ada, hers) == Ok(True)
  assert held([], bo, hub.server <> "/find") == Ok(True)
}
