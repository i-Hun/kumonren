//// Servers that want the key of the person who asks.

import approvals
import gleam/dynamic/decode
import gleam/http.{Get, Post, Put}
import gleam/http/response
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/result
import gleam/string
import gleam/uri
import hub/api_session_support.{type Browser}
import hub/company_people
import hub/context.{type Context, Context, McpTools}
import hub/mcp/tools_support.{type Hub, Hub, Works}
import hub/router
import hub/send_record
import hub/send_support
import hub/support.{type Turn, Turn}
import mcp_hub
import pog
import wisp/simulate

fn publish(hub: tools_support.Hub) -> Nil {
  tools_support.text("ask")
  |> tools_support.personal
  |> tools_support.publish(hub, _)
}

pub fn without_a_key_of_the_person_nothing_is_sent_test() -> Nil {
  use hub <- tools_support.hub(Works)
  publish(hub)
  let #(_, turn) = send_support.claimed(hub.context)
  let connects =
    "the person who asks connects their own account of "
    <> hub.server
    <> " in Kumoren"
  let words = json.to_string(json.string(hub.server <> "/find"))
  let found =
    tools_support.ask(hub, turn, "q", "find_tools", [#("text", words)])
  assert string.contains(
    send_support.content(found),
    hub.server <> "/find (works after " <> connects <> "): Finds a customer",
  )
  let call = fn(id, tool) { tools_support.call(hub, turn, id, tool, "{}") }
  let refusal = "not sent: it works after " <> connects
  assert send_support.content(call("c1", "find")) == refusal
  // Nobody is asked about a call that cannot go out.
  assert send_support.content(call("c2", "drop")) == refusal
  let listed = fn(id, tool) {
    let arguments =
      "{\"tool\":\"" <> hub.server <> "/" <> tool <> "\",\"arguments\":{}}"
    support.call(hub.context, turn, turn.token, "send", id, [
      #("call_id", json.string(id)),
      #("tool", json.string("call_tools")),
      #("arguments", json.string(arguments)),
      #("whole", json.bool(True)),
    ])
  }
  assert send_support.content(listed("c3", "drop")) == refusal
  assert send_support.content(listed("c4", "find")) == refusal
  assert list.map(["c2", "c3"], fn(id) {
      let question = send_record.request_id(turn.id, id)
      approvals.find_question(hub.db, question)
    })
    == [Ok(option.None), Ok(option.None)]
  assert tools_support.sends(hub) == 0
}

/// The server shows each person what their account at the provider may see.
fn server_of_rights(hub: Hub) -> Hub {
  let assert Ok(vault) = mcp_hub.vault(string.repeat("s", 32))
  // The provider puts into the key what the account that signed in may do.
  let keys =
    mcp_hub.keys(hub.db, vault, fn(_, form) {
      let assert Ok(account) = list.key_find(form, "code")
      Ok(
        "{\"access_token\":\"at-" <> account <> "\",\"token_type\":\"Bearer\"}",
      )
    })
  // A server of 2025-11-25 is greeted by the gateway before it asks the hub, so
  // the hub sends the key of the person with the call.
  tools_support.text("ask")
  |> tools_support.personal
  |> string.replace("2026-07-28", "2025-11-25")
  |> tools_support.publish(hub, _)
  let assert Some(mcp) = hub.context.mcp
  let gateway = fn(headers: List(#(String, String)), body) {
    use _ <- result.map(mcp.gateway(headers, body))
    let has = fn(key) {
      list.any(headers, fn(header) { string.contains(header.1, key) })
    }
    let seen = case has("at-manager"), has("at-clerk") {
      True, False -> "every customer"
      False, True -> "own customers"
      _, _ -> "no one key"
    }
    "{\"id\":1,\"result\":{\"isError\":false,\"content\":[{\"type\":\"text\",\"text\":\""
    <> seen
    <> "\"}]}}"
  }
  let mcp = Some(McpTools(..mcp, keys:, gateway:))
  Hub(..hub, context: Context(..hub.context, mcp:))
}

fn connect(hub: Hub, browser: Browser, account: String) -> Nil {
  let request =
    api_session_support.ask(browser, Post, "/api/v1/connections/" <> hub.server)
    |> api_session_support.with_key(browser.form_key)
  let response = router.handle(request, hub.context)
  let body = simulate.read_body(response)
  assert response.status == 200 as body
  let assert Ok(address) = uri.parse(support.text_of(body, "address"))
  let assert Some(query) = address.query
  let assert Ok(query) = uri.parse_query(query)
  let assert Ok(state) = list.key_find(query, "state")
  let assert Ok(header) = response.get_header(response, "set-cookie")
  let assert Ok(#(cookie, _)) = string.split_once(header, ";")
  let back =
    "/connections/callback/"
    <> hub.server
    <> "?"
    <> uri.query_to_string([#("state", state), #("code", account)])
  let response =
    simulate.request(Get, back)
    |> api_session_support.with_cookie(browser.cookie <> "; " <> cookie)
    |> router.handle(hub.context)
  assert response.get_header(response, "location")
    == Ok("/app/connections?result=connected")
}

/// A turn of the person in the browser.
fn turn_of(context: Context, browser: Browser) -> Turn {
  let name = support.fresh("rights")
  let question = "Compare " <> name
  let response =
    api_session_support.message(browser, name, question)
    |> api_session_support.with_key(browser.form_key)
    |> router.handle(context)
  assert response.status == 202
  let #(claim_key, body) = support.claim_until(context, question, 1000)
  Turn(
    id: support.text_of(body, "turn_id"),
    token: support.text_of(body, "token"),
    claim_key:,
  )
}

pub fn people_with_different_rights_get_different_results_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let #(_, ann, _) = api_session_support.company(hub.context, "Ann")
  let #(context, bob, _) = api_session_support.company(hub.context, "Bob")
  let hub = server_of_rights(Hub(..hub, context:))
  connect(hub, ann, "manager")
  connect(hub, bob, "clerk")
  let found = fn(browser) {
    let turn = turn_of(hub.context, browser)
    send_support.content(tools_support.call(hub, turn, "c1", "find", "{}"))
  }
  assert found(ann) == "every customer"
  assert found(bob) == "own customers"
}

fn keys_of(db: pog.Connection, person: String) -> Int {
  let assert Ok(returned) =
    pog.query("select count(*) from mcp_hub.person_key where person = $1")
    |> pog.parameter(pog.text(person))
    |> pog.returning(decode.at([0], decode.int))
    |> pog.execute(db)
  let assert [count] = returned.rows
  count
}

pub fn a_person_who_is_shut_out_leaves_no_key_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let #(_, ann, ann_id) = api_session_support.company(hub.context, "Ann")
  let #(context, admin, admin_id) =
    api_session_support.company(hub.context, "Admin")
  let hub = server_of_rights(Hub(..hub, context:))
  connect(hub, ann, "manager")
  assert keys_of(hub.db, ann_id) == 1
  use <- company_people.appointed(hub.db, admin_id)
  let response =
    api_session_support.ask(
      admin,
      Put,
      "/api/v1/people/" <> ann_id <> "/access",
    )
    |> simulate.json_body(json.object([#("admitted", json.bool(False))]))
    |> api_session_support.with_key(admin.form_key)
    |> router.handle(hub.context)
  assert response.status == 200
  assert keys_of(hub.db, ann_id) == 0
}
