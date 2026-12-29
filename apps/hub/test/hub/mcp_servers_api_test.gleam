//// The MCP servers of the company through the public API: who sees them, and
//// that a key goes in and never comes out.

import audit
import gleam/dynamic/decode
import gleam/http.{Delete, Get, Post, Put}
import gleam/http/request.{Request}
import gleam/http/response
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/result
import gleam/string
import gleam/uri
import hub/action_log_support
import hub/api_session_support.{type Browser}
import hub/company_people
import hub/context.{type Context}
import hub/mcp/sign_in_stand_in
import hub/mcp/tools_support.{Works}
import hub/router
import wisp
import wisp/simulate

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

pub fn a_key_is_kept_and_never_given_back_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let #(context, admin, id) =
    api_session_support.company(hub.context, "Ada Admin")
  use <- company_people.appointed(hub.database, id)
  let team = company_people.team_of(hub.database, id, id)
  let name = hub.server <> "-web"
  let server = "/api/v1/mcp-servers/" <> name
  let text = tools_support.text("ask")
  let publish = fn(teams) {
    send(context, admin, Put, server, [
      #("text", json.string(text)),
      #("teams", teams),
    ])
  }
  assert publish(json.array([team], json.string))
    == #(200, "{\"version\":1,\"new_version\":true}")
  let key = "Bearer only-the-server-knows"
  let #(status, body) =
    send(context, admin, Put, server <> "/key", [
      #("header", json.string("authorization")),
      #("value", json.string(key)),
    ])
  assert #(status, body) == #(204, "")
  let assert #(200, shown) =
    send(context, admin, Get, "/api/v1/mcp-servers", [])
  assert string.contains(shown, "\"key_header\":\"authorization\"")
  assert string.contains(shown, "\"teams\":[\"" <> team <> "\"]")
  assert !string.contains(shown, "only-the-server-knows")
  assert publish(json.null()) == #(200, "{\"version\":1,\"new_version\":false}")
  assert publish(json.array([], json.string))
    == #(422, "{\"error\":\"invalid_teams\"}")
}

pub fn a_server_is_connected_from_its_address_alone_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let #(context, admin, id) =
    api_session_support.company(hub.context, "Ada Admin")
  use <- company_people.appointed(hub.database, id)
  let #(context, url) = sign_in_stand_in.at(context)
  let name = hub.server <> "-found"
  let post = fn(cookie, path, body) {
    api_session_support.ask(admin, Post, path)
    |> api_session_support.with_cookie(cookie)
    |> api_session_support.with_key(admin.form_key)
    |> simulate.json_body(json.object(body))
    |> router.handle(context)
  }
  let began =
    post(admin.cookie, "/api/v1/mcp-server-drafts", [
      #("name", json.string(name)),
      #("url", json.string(url)),
    ])
  assert began.status == 200
  let assert Ok(address) =
    json.parse(simulate.read_body(began), decode.at(["sign_in"], decode.string))
  let assert Ok(#("https://login.example/authorize", query)) =
    string.split_once(address, "?")
  let assert Ok(fields) = uri.parse_query(query)
  let assert Ok(state) = list.key_find(fields, "state")
  let cookie = sign_in_stand_in.cookies(admin.cookie, began)
  // The provider sends the browser back.
  let back =
    api_session_support.ask(admin, Get, "/connections/callback/" <> name)
    |> api_session_support.with_cookie(cookie)
    |> fn(request) {
      Request(
        ..request,
        query: Some(uri.query_to_string([#("state", state), #("code", "c")])),
      )
    }
    |> router.handle(context)
  assert response.get_header(back, "location")
    == Ok("/app/mcp-servers?sign_in=done")
  let cookie = sign_in_stand_in.cookies(cookie, back)
  let read = post(cookie, "/api/v1/mcp-server-drafts/signed-in", [])
  let body = simulate.read_body(read)
  assert read.status == 200 as body
  let assert Ok(text) = json.parse(body, decode.at(["text"], decode.string))
  assert string.contains(text, "\"client_id\":\"made-for-us\"")
  assert string.contains(text, "\"name\":\"find\"")
  // The key read the tools and went nowhere else.
  assert !string.contains(body, sign_in_stand_in.key)
  let assert Some(mcp) = context.mcp
  assert mcp.keys.connected(id)
    |> result.map(list.filter(_, fn(one) { one.0 == name }))
    == Ok([])
  let #(published, _) =
    send(context, admin, Put, "/api/v1/mcp-servers/" <> name, [
      #("text", json.string(text)),
      #("teams", json.null()),
    ])
  assert published == 200
}

pub fn whoever_is_no_administrator_sees_and_changes_nothing_test() -> Nil {
  use hub <- tools_support.hub(Works)
  tools_support.publish(hub, tools_support.text("ask"))
  let #(context, bo, id) = api_session_support.company(hub.context, "Bo")
  let server = "/api/v1/mcp-servers/" <> hub.server
  let before = action_log_support.mark(hub.database)
  [
    send(context, bo, Get, "/api/v1/mcp-servers", []),
    send(context, bo, Post, "/api/v1/mcp-server-drafts", [
      #("url", json.string("http://crm/mcp")),
    ]),
    send(context, bo, Put, server, [
      #("text", json.string(tools_support.text("allow"))),
      #("teams", json.null()),
    ]),
    send(context, bo, Put, server <> "/on", [#("on", json.bool(False))]),
    send(context, bo, Put, server <> "/key", [
      #("header", json.string("x-key")),
      #("value", json.string("k")),
    ]),
    send(context, bo, Delete, server <> "/key", []),
  ]
  |> list.each(fn(answer) {
    assert answer == #(403, "{\"error\":\"forbidden\"}")
  })
  let entries =
    action_log_support.after(hub.database, before)
    |> action_log_support.who
  assert list.filter(entries, fn(entry) {
      entry.1 == audit.Person(id) && entry.3 == audit.Denied
    })
    |> list.map(fn(entry) { entry.0 })
    == ["mcp.servers_read", ..list.repeat("mcp.server_changed", 5)]
}
