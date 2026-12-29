//// A person connects their account at the provider of an MCP server, with a
//// stand-in for the provider. The keys are those of the real module.

import gleam/http.{type Method, Delete, Get, Post}
import gleam/http/response
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleam/uri
import hub/api_session_support.{type Browser}
import hub/context.{type Context, Context, McpTools}
import hub/mcp/tools_support.{type Hub, Hub, Works}
import hub/operator.{Disable, Restored}
import hub/router
import hub/support
import mcp_hub
import wisp.{type Response}
import wisp/simulate

type Person {
  Person(id: String, browser: Browser)
}

/// A hub of a company with a server that wants the key of each person.
fn with_people(run: fn(Hub, Person, Person) -> Nil) -> Nil {
  use hub <- tools_support.hub(Works)
  tools_support.text("ask")
  |> tools_support.personal
  |> tools_support.publish(hub, _)
  let #(_, browser, id) = api_session_support.company(hub.context, "Ann")
  let ann = Person(id:, browser:)
  let #(context, browser, id) = api_session_support.company(hub.context, "Bob")
  run(Hub(..hub, context:), ann, Person(id:, browser:))
}

fn ask(hub: Hub, person: Person, method: Method, path: String) -> Response {
  api_session_support.ask(person.browser, method, path)
  |> api_session_support.with_key(person.browser.form_key)
  |> router.handle(hub.context)
}

/// The cookie of an attempt that has begun and its state.
fn begin(hub: Hub, person: Person) -> #(String, String) {
  let response = ask(hub, person, Post, "/api/v1/connections/" <> hub.server)
  let body = simulate.read_body(response)
  assert response.status == 200 as body
  let assert Ok(address) = uri.parse(support.text_of(body, "address"))
  assert address.host == Some("login.example")
  let assert Some(query) = address.query
  let assert Ok(query) = uri.parse_query(query)
  let assert Ok(state) = list.key_find(query, "state")
  let assert Ok(header) = response.get_header(response, "set-cookie")
  assert string.starts_with(header, "__Host-kumonren_connect=")
  let assert Ok(#(cookie, _)) = string.split_once(header, ";")
  #(cookie, state)
}

fn callback(server: String, query: List(#(String, String))) -> String {
  "/connections/callback/" <> server <> "?" <> uri.query_to_string(query)
}

/// Where the page of the connections says how it ended.
fn return(
  hub: Hub,
  person: Person,
  cookie: String,
  query: List(#(String, String)),
) -> String {
  return_to(hub, hub.server, person, cookie, query)
}

fn return_to(
  hub: Hub,
  server: String,
  person: Person,
  cookie: String,
  query: List(#(String, String)),
) -> String {
  let cookies = person.browser.cookie <> "; " <> cookie
  let response =
    simulate.request(Get, callback(server, query))
    |> api_session_support.with_cookie(cookies)
    |> router.handle(hub.context)
  assert response.status == 303
  let assert Ok(cleared) = response.get_header(response, "set-cookie")
  assert string.contains(cleared, "Max-Age=0")
  let assert Ok("/app/connections?result=" <> result) =
    response.get_header(response, "location")
  result
}

fn connect(hub: Hub, person: Person) -> Nil {
  let #(cookie, state) = begin(hub, person)
  assert return(hub, person, cookie, [#("state", state), #("code", "good")])
    == "connected"
  Nil
}

fn is_connected(hub: Hub, person: Person) -> Bool {
  let shown = simulate.read_body(ask(hub, person, Get, "/api/v1/connections"))
  let server = json.to_string(json.string(hub.server))
  let with = fn(connected) {
    string.contains(
      shown,
      "{\"server\":"
        <> server
        <> ",\"description\":\"Customers\",\"connected\":"
        <> connected
        <> ",",
    )
  }
  assert with("true") != with("false") as shown
  with("true")
}

fn has_key(hub: Hub, person: Person) -> Bool {
  let assert Some(mcp) = hub.context.mcp
  let assert Ok(kept) = mcp.keys.connected(person.id)
  list.any(kept, fn(one) { one.0 == hub.server })
}

pub fn a_person_connects_only_their_own_account_test() -> Nil {
  use hub, ann, bob <- with_people
  assert !is_connected(hub, ann)
  connect(hub, ann)
  assert is_connected(hub, ann)
  assert !is_connected(hub, bob)
  connect(hub, bob)
  let path = "/api/v1/connections/" <> hub.server
  assert ask(hub, bob, Delete, path).status == 200
  assert !is_connected(hub, bob)
  assert is_connected(hub, ann)
}

pub fn nobody_ends_the_sign_in_of_another_browser_test() -> Nil {
  use hub, ann, bob <- with_people
  let #(cookie, state) = begin(hub, ann)
  let #(other, _) = begin(hub, ann)
  let good = [#("state", state), #("code", "good")]
  // The page of somebody who wants Bob to work in the account of Ann.
  assert return(hub, bob, cookie, good) == "attempt_refused"
  assert return(hub, bob, "", good) == "attempt_refused"
  assert return(hub, ann, other, good) == "attempt_refused"
  assert return(hub, ann, cookie <> "x", good) == "attempt_refused"
  assert return(hub, ann, cookie, [#("code", "good")]) == "attempt_refused"
  assert return(hub, ann, cookie, [#("state", "x"), #("code", "good")])
    == "attempt_refused"
  // The provider of another server sent the browser on.
  assert return_to(hub, "other", ann, cookie, good) == "attempt_refused"
  let denied = [#("state", state), #("error", "access_denied")]
  assert return(hub, ann, cookie, denied) == "provider_refused"
  assert !has_key(hub, ann)
  assert !has_key(hub, bob)
  assert return(hub, ann, cookie, good) == "connected"
}

pub fn without_a_session_the_way_back_leads_nowhere_test() -> Nil {
  use hub, ann, _ <- with_people
  let #(cookie, state) = begin(hub, ann)
  let query = [#("state", state), #("code", "good")]
  let response =
    simulate.request(Get, callback(hub.server, query))
    |> api_session_support.with_cookie(cookie)
    |> router.handle(hub.context)
  assert response.status >= 400
  assert !has_key(hub, ann)
}

pub fn whoever_is_shut_out_leaves_no_key_test() -> Nil {
  use hub, ann, bob <- with_people
  connect(hub, ann)
  connect(hub, bob)
  let assert Ok(_) = operator.run(hub.database, Disable(ann.id))
  assert !has_key(hub, ann)
  assert has_key(hub, bob)
  // Somebody may have taken a key back since the backup.
  let assert Ok(report) = operator.run(hub.database, Restored(None))
  assert string.contains(report, " keys of people deleted")
  assert !has_key(hub, bob)
}

/// The provider answers slowly, and the person is shut out meanwhile.
pub fn whoever_is_shut_out_on_the_way_gets_no_key_test() -> Nil {
  use hub, ann, _ <- with_people
  let assert Ok(vault) = mcp_hub.vault(string.repeat("s", 32))
  let keys =
    mcp_hub.keys(hub.database, vault, fn(_, _) {
      let assert Ok(_) = operator.run(hub.database, Disable(ann.id))
      Ok("{\"access_token\":\"at-1\",\"token_type\":\"Bearer\"}")
    })
  let assert Some(mcp) = hub.context.mcp
  let mcp = Some(McpTools(..mcp, keys:))
  let hub = Hub(..hub, context: Context(..hub.context, mcp:))
  let #(cookie, state) = begin(hub, ann)
  assert return(hub, ann, cookie, [#("state", state), #("code", "good")])
    == "attempt_refused"
  assert !has_key(hub, ann)
}

pub fn a_key_goes_also_when_no_server_is_configured_test() -> Nil {
  use hub, ann, _ <- with_people
  connect(hub, ann)
  let without: Context = Context(..hub.context, mcp: None)
  let path = "/api/v1/connections/" <> hub.server
  assert ask(Hub(..hub, context: without), ann, Delete, path).status == 200
  assert !has_key(hub, ann)
}
