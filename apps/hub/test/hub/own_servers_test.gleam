//// A person's own MCP servers through the public API: whose they are, which
//// addresses are taken, and who may add one.

import gleam/http.{Get, Put}
import gleam/json
import gleam/option.{None, Some}
import gleam/string
import hub/api_session_support.{type Browser}
import hub/company_people
import hub/context.{type Context, Context, McpTools}
import hub/mcp/private_authority_test as certified
import hub/mcp/tools_support.{Works}
import hub/own_servers
import hub/router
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

/// The hub of the test, where every name stands for `address`.
fn naming(context: Context, open: Bool, address: List(Int)) -> Context {
  let assert Some(mcp) = context.mcp
  let own = own_servers.Policy(open, fn(_) { [address] })
  Context(..context, mcp: Some(McpTools(..mcp, own:)))
}

const outside = [93, 184, 216, 34]

pub fn a_person_adds_a_server_of_their_own_test() -> Nil {
  use hub <- tools_support.hub(Works)
  use directory <- certified.with_certificates
  let url = certified.address("localhost", certified.serve(directory))
  let #(context, bo, id) = api_session_support.company(hub.context, "Bo")
  let context = certified.trusting(context, directory)
  // The certificate is checked by the name, whatever address the name has.
  let context = naming(context, True, outside)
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
  assert string.contains(shown, "\"on\":true")
  // Nobody else sees it, and nobody else switches it.
  let #(_, colleague, _) = api_session_support.company(hub.context, "Cy")
  assert !string.contains(listed(colleague), name)
  let switch = fn(who, on) {
    send(context, who, Put, path <> "/" <> name <> "/on", [
      #("on", json.bool(on)),
    ]).0
  }
  assert switch(colleague, False) == 404
  assert switch(bo, False) == 200
  assert string.contains(listed(bo), "\"on\":false")
  // Adding it again reads the tools again and switches it on.
  assert add() == #(200, "{\"name\":\"" <> name <> "\"}")
  assert string.contains(listed(bo), "\"on\":true")
}

pub fn only_a_public_https_address_is_taken_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let #(context, bo, _) = api_session_support.company(hub.context, "Bo")
  let add = fn(context, url) {
    send(context, bo, Put, path <> "/notes", [#("url", json.string(url))])
  }
  let public = naming(context, True, outside)
  assert add(public, "http://tools.example/mcp")
    == #(
      422,
      "{\"error\":\"invalid_url\",\"problem\":\"the address has to begin with https://\"}",
    )
  let refused = #(
    422,
    "{\"error\":\"invalid_url\",\"problem\":\"the address is not a public one\"}",
  )
  let inside = naming(context, True, [10, 0, 0, 7])
  assert add(inside, "https://tools.example/mcp") == refused
  let loopback = naming(context, True, [127, 0, 0, 1])
  assert add(loopback, "https://tools.example/mcp") == refused
  assert send(context, bo, Get, path, []).1
    == "{\"configured\":true,\"allowed\":true,\"servers\":[]}"
}

pub fn the_company_may_keep_this_to_administrators_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let #(context, bo, _) = api_session_support.company(hub.context, "Bo")
  let #(_, ada, admin) = api_session_support.company(hub.context, "Ada")
  use <- company_people.appointed(hub.database, admin)
  let closed = naming(context, False, outside)
  assert send(closed, bo, Put, path <> "/notes", [
      #("url", json.string("https://tools.example/mcp")),
    ]).0
    == 403
  assert string.contains(send(closed, bo, Get, path, []).1, "\"allowed\":false")
  assert string.contains(send(closed, ada, Get, path, []).1, "\"allowed\":true")
}

pub fn the_name_and_the_setting_test() -> Nil {
  let mine = own_servers.name("notes", "ada")
  assert string.starts_with(mine, "notes-")
  assert own_servers.name(mine, "ada") == mine
  assert own_servers.name("notes", "bo") != mine
  assert own_servers.open(None) == Ok(True)
  assert own_servers.open(Some("administrators")) == Ok(False)
  assert own_servers.open(Some("nobody")) == Error(own_servers.BadSetting)
}
