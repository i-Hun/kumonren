//// Servers that want the key of the person who asks.

import approvals
import exception
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/http.{Get, Post, Put}
import gleam/http/response
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/result
import gleam/string
import gleam/uri
import hub/agent_support
import hub/api_session_support.{type Browser}
import hub/company_people
import hub/context.{type Context, Context, McpTools}
import hub/mcp/approval
import hub/mcp/tools_support.{type Hub, Hub, Works}
import hub/router
import hub/send_record
import hub/send_support
import hub/support.{type Turn, Turn}
import mcp_calls
import mcp_hub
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
    <> " in Kumonren"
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
      approvals.find_question(hub.database, question)
    })
    == [Ok(option.None), Ok(option.None)]
  assert tools_support.sends(hub) == 0
}

/// The server shows each person what their account at the provider may see.
pub fn server_of_rights(hub: Hub) -> Hub {
  let assert Ok(vault) = mcp_hub.vault(string.repeat("s", 32))
  // The provider puts into the key what the account that signed in may do.
  let keys =
    mcp_hub.keys(hub.database, vault, fn(_, form) {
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
    use reply <- result.map(mcp.gateway(headers, body))
    case json.parse(reply, decode.at(["result", "isError"], decode.bool)) {
      Ok(False) -> {
        let has = fn(key) {
          list.any(headers, fn(header) {
            header.0 == "x-kumonren-key"
            && string.ends_with(header.1, " Bearer " <> key)
          })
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
      Ok(True) | Error(_) -> reply
    }
  }
  let mcp = Some(McpTools(..mcp, keys:, gateway:))
  Hub(..hub, context: Context(..hub.context, mcp:))
}

pub fn connect(hub: Hub, browser: Browser, account: String) -> Nil {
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

fn approved(hub: Hub) -> #(String, Turn) {
  let context = hub.context
  let name = support.fresh("agent")
  agent_support.publish(
    hub.database,
    "company",
    name,
    1,
    "tools: [send, " <> hub.server <> "/*]\n",
    "Look up customers.",
  )
  let session = support.fresh("session")
  let question = support.fresh("question")
  let assert #(202, _) =
    agent_support.say(context, session, question, "company/" <> name)
  let #(turn, _) = agent_support.claimed(context, question)
  let drop = fn(turn) { tools_support.call(hub, turn, "c1", "drop", "{}") }
  assert drop(turn) == send_support.waiting
  let assert #(200, _) = send_support.wait(context, turn)
  let assert [card] = send_support.cards(context, session)
  let assert #(200, _) =
    send_support.answer(context, session, turn.id, card, "approve")
  let #(turn, _) = agent_support.claimed(context, question)
  #(session, turn)
}

pub fn disconnect(hub: Hub) -> Nil {
  assert mcp_hub.disconnect_person_key(hub.database, hub.server, "local")
    == Ok(True)
}

pub fn an_ordinary_send_cannot_replay_an_approved_mcp_answer_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let hub = server_of_rights(hub)
  connect(hub, api_session_support.sign_in(hub.context), "manager")
  let #(_, turn) = approved(hub)
  let drop = tools_support.call(hub, turn, "c1", "drop", "{}")
  assert send_support.content(drop) == "every customer"
  disconnect(hub)
  let other = send_support.send(hub.context, turn, "c1", send_support.arguments)
  assert string.contains(send_support.content(other), "other arguments")
  assert !string.contains(other.1, "every customer")
  assert tools_support.sends(hub) == 1
}

pub fn a_refused_approval_does_not_revive_on_reconnect_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let hub = server_of_rights(hub)
  let browser = api_session_support.sign_in(hub.context)
  connect(hub, browser, "manager")
  let #(_, turn) = approved(hub)
  let call = fn() { tools_support.call(hub, turn, "c1", "drop", "{}") }
  disconnect(hub)
  let refusal = call()
  assert string.contains(send_support.content(refusal), "not sent")
  connect(hub, browser, "manager")
  let retried = call()
  let id = send_record.request_id(turn.id, "c1")
  let assert Ok(Some(question)) = approvals.find_question(hub.database, id)
  assert #(retried, question.state, tools_support.sends(hub))
    == #(refusal, approvals.Used, 0)
}

pub fn a_base_turn_loses_access_to_its_saved_answers_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let hub = server_of_rights(hub)
  connect(hub, api_session_support.sign_in(hub.context), "manager")
  let #(_, turn) = tools_support.allowed(hub, "approved", "{}")
  let answers = fn() {
    list.map([#("approved", "drop"), #("free", "find")], fn(pair) {
      tools_support.call(hub, turn, pair.0, pair.1, "{}")
      |> send_support.content
    })
  }
  assert answers() == ["every customer", "every customer"]
  assert answers() == ["every customer", "every customer"]
  disconnect(hub)
  assert list.all(answers(), string.starts_with(_, "not sent"))
  assert tools_support.sends(hub) == 2
}

pub fn replacing_a_personal_route_with_a_shared_one_hides_both_receipts_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let hub = server_of_rights(hub)
  connect(hub, api_session_support.sign_in(hub.context), "manager")
  let #(_, turn) = approved(hub)
  let answers = fn() {
    list.map([#("c1", "drop"), #("free", "find")], fn(pair) {
      tools_support.call(hub, turn, pair.0, pair.1, "{}")
      |> send_support.content
    })
  }
  assert answers() == ["every customer", "every customer"]
  disconnect(hub)
  tools_support.publish(hub, tools_support.text("ask"))
  assert list.all(answers(), string.starts_with(_, "not sent"))
  assert tools_support.sends(hub) == 2
}

/// A written agent can use the person's connection, not keep its authority.
pub fn disconnecting_hides_even_a_written_agents_saved_answers_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let hub = server_of_rights(hub)
  let context = hub.context
  let browser = api_session_support.sign_in(context)
  connect(hub, browser, "manager")
  let #(session, turn) = approved(hub)
  let drop = fn(turn) { tools_support.call(hub, turn, "c1", "drop", "{}") }
  let find = fn() { tools_support.call(hub, turn, "c2", "find", "{}") }
  let line = "{\"tool\":\"" <> hub.server <> "/find\",\"arguments\":{}}"
  let send = fn(id, tool, text) {
    support.call(context, turn, turn.token, "send", "list", [
      #("call_id", json.string(id)),
      #("tool", json.string(tool)),
      #("arguments", json.string(text)),
      #("whole", json.bool(True)),
    ])
  }
  let list = fn() { send("calls", "call_tools", line) }
  let plan =
    line
    <> "\n{\"tool\":\""
    <> hub.server
    <> "/find\",\"arguments\":{\"id\":\"ID\"},\"with\":{\"ID\":\"1/id\"}}"
  let step = fn() { send("plan/1", "call_tool", line) }
  assert send_support.content(drop(turn)) == "every customer"
  assert send_support.content(find()) == "every customer"
  assert list() == #(200, "{\"state\":\"ready\",\"content\":\"\"}")
  assert send("plan", "call_tools", plan)
    == #(200, "{\"state\":\"ready\",\"content\":\"in_order\"}")
  assert send_support.content(step()) == "{\"answer\":\"every customer\"}"
  assert tools_support.sends(hub) == 3
  let reference = hub.server <> "/find"
  let place = "personal:http://crm/mcp"
  let assert Ok(mcp_calls.New) =
    mcp_calls.start_call(
      hub.database,
      turn_id: turn.id,
      call_id: "pending",
      tool: reference,
      arguments: "{}",
      session_id: session,
      address: option.None,
      place: Some(place),
      plan: option.None,
      limit: option.None,
    )
  let assert Ok(True) =
    mcp_hub.disconnect_person_key(hub.database, hub.server, "local")
  let params =
    "{\"_meta\":{\"kumonren.dev/call\":\"pending\"},\"arguments\":{}}"
  let assert Some(mcp) = context.mcp
  assert approval.approve(
      context,
      mcp.keys,
      turn.token,
      reference,
      params,
      mcp_hub.allow,
      place,
    )
    == Ok(mcp_hub.not_approved)
  let denied =
    "not sent: it works after the person who asks connects their own account of "
    <> hub.server
    <> " in Kumonren"
  assert send_support.content(find()) == denied
  assert send_support.content(drop(turn)) == denied
  assert send_support.content(list()) == denied
  assert send_support.content(step()) == denied
  assert tools_support.sends(hub) == 0
}

/// Older servers greet the gateway with the key before the gateway asks for
/// a decision. Revocation after the lookup must prevent even that greeting.
pub fn a_disconnected_key_never_reaches_the_gateway_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let hub = server_of_rights(hub)
  let context = hub.context
  connect(hub, api_session_support.sign_in(context), "manager")
  let #(_, turn) = send_support.claimed(context)
  let assert Some(mcp) = context.mcp
  let sent = process.new_subject()
  let gateway = fn(headers, body) {
    process.send(sent, Nil)
    mcp.gateway(headers, body)
  }
  let mcp = Some(McpTools(..mcp, gateway:))
  // The owner of the send record is read after the key is ready.
  let owner = fn(session) {
    let assert Ok(True) =
      mcp_hub.disconnect_person_key(hub.database, hub.server, "local")
    context.conversations.owner(session)
  }
  let conversations = context.Conversations(..context.conversations, owner:)
  let hub = Hub(..hub, context: Context(..context, mcp:, conversations:))
  let #(_, body) = tools_support.call(hub, turn, "find", "find", "{}")
  assert process.receive(sent, 0) == Error(Nil)
  assert !string.contains(body, "at-manager")
  assert !string.contains(body, "every customer")
}

pub fn a_plan_cannot_forward_a_disconnected_sources_answer_test() -> Nil {
  plan_after_disconnect(BetweenSteps)
}

pub fn a_replacement_source_cannot_release_a_finished_plans_answer_test() -> Nil {
  plan_after_disconnect(AfterCompletion)
}

pub fn the_source_is_checked_again_before_the_gateway_receives_a_value_test() -> Nil {
  plan_after_disconnect(BeforeGateway)
}

pub fn the_gateway_rechecks_the_source_before_authorizing_the_destination_test() -> Nil {
  plan_after_disconnect(AtDecision)
}

type Disconnect {
  BetweenSteps
  BeforeGateway
  AtDecision
  AfterCompletion
}

fn plan_after_disconnect(timing: Disconnect) -> Nil {
  let at_send = timing == BeforeGateway
  let at_decision = timing == AtDecision
  let marker = "{\"private\":\"only-manager\"}"
  let result =
    tools_support.Says(
      "\"result\":{\"content\":[{\"type\":\"text\",\"text\":"
      <> json.to_string(json.string(marker))
      <> "}]}",
    )
  let meanwhile = fn(hub: Hub) {
    case at_decision && tools_support.sends(hub) == 1 {
      True -> disconnect(hub)
      False -> Nil
    }
  }
  use hub <- tools_support.hub_that(result, meanwhile)
  publish(hub)
  connect(hub, api_session_support.sign_in(hub.context), "manager")
  let destination = Hub(..hub, server: support.fresh("destination"))
  tools_support.publish(destination, tools_support.text("allow"))
  use <- exception.defer(fn() {
    assert mcp_hub.switch_server(
        mcp_hub.catalog(hub.database),
        "company",
        destination.server,
        mcp_hub.off,
        "local",
      )
      == Ok(Nil)
  })
  let #(_, turn) = send_support.claimed(hub.context)
  let a = "{\"tool\":\"" <> hub.server <> "/find\",\"arguments\":{}}"
  let b =
    "{\"tool\":\""
    <> destination.server
    <> "/find\",\"arguments\":{\"id\":\"ID\"},\"with\":{\"ID\":\"1/private\"}}"
  let send = fn(context, id, tool, text) {
    support.call(context, turn, turn.token, "send", "plan", [
      #("call_id", json.string(id)),
      #("tool", json.string(tool)),
      #("arguments", json.string(text)),
      #("whole", json.bool(True)),
    ])
  }
  assert send(hub.context, "p", "call_tools", a <> "\n" <> b)
    == #(200, "{\"state\":\"ready\",\"content\":\"in_order\"}")
  let first = send(hub.context, "p/1", "call_tool", a)
  assert string.contains(first.1, "only-manager")
  let context = hub.context
  let assert Some(mcp) = context.mcp
  let sent = process.new_subject()
  let gateway = fn(headers, body) {
    process.send(sent, Nil)
    mcp.gateway(headers, body)
  }
  let owner = fn(session) {
    case at_send {
      True -> disconnect(hub)
      False -> Nil
    }
    context.conversations.owner(session)
  }
  let conversations = context.Conversations(..context.conversations, owner:)
  let context =
    Context(..context, mcp: Some(McpTools(..mcp, gateway:)), conversations:)
  case timing {
    BeforeGateway | AtDecision -> Nil
    BetweenSteps -> disconnect(hub)
    AfterCompletion -> {
      let second = send(hub.context, "p/2", "call_tool", b)
      assert string.contains(second.1, "only-manager")
      assert tools_support.sends(hub) == 2
      disconnect(hub)
      tools_support.publish(hub, tools_support.text("allow"))
      assert string.contains(
        send_support.content(send(context, "p", "call_tools", a <> "\n" <> b)),
        "not sent",
      )
    }
  }
  case at_decision || timing == AfterCompletion {
    True -> Nil
    False -> {
      assert tools_support.sends(hub) == 1
    }
  }
  let next = send(context, "p/2", "call_tool", b)
  assert tools_support.sends(hub) == 0
  assert !string.contains(next.1, "only-manager")
  let assert Ok(connections) = mcp.keys.connected("local")
  assert !list.any(connections, fn(connection) { connection.0 == hub.server })
  case at_decision {
    True -> {
      assert process.receive(sent, 0) == Ok(Nil)
      assert string.contains(send_support.content(next), "not sent")
    }
    False -> {
      assert process.receive(sent, 0) == Error(Nil)
    }
  }
}

pub fn a_person_who_is_shut_out_leaves_no_key_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let #(_, ann, ann_id) = api_session_support.company(hub.context, "Ann")
  let #(context, admin, admin_id) =
    api_session_support.company(hub.context, "Admin")
  let hub = server_of_rights(Hub(..hub, context:))
  connect(hub, ann, "manager")
  let assert Some(mcp) = hub.context.mcp
  let assert Ok([#(server, _)]) = mcp.keys.connected(ann_id)
  assert server == hub.server
  use <- company_people.appointed(hub.database, admin_id)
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
  assert mcp.keys.connected(ann_id) == Ok([])
}
