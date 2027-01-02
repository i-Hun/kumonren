//// The preview of a change of the permission rules: what it says is
//// what calls then meet, and it changes nothing.

import approval_rules.{Rule}
import approvals
import audit
import autonomy_store
import envoy
import exception
import gleam/dict
import gleam/erlang/process
import gleam/http.{Post}
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/action_log_support
import hub/api_session_support.{type Browser}
import hub/autonomy
import hub/company_people
import hub/context.{type Context, Context, McpTools}
import hub/gateway
import hub/mcp/tools_support.{type Hub}
import hub/policy_decision.{
  Allow, Ask, ByLevel, ByMark, ByPerson, ByRule, Decision, Deny, Example,
}
import hub/policy_examples
import hub/policy_preview.{Draft, Row}
import hub/send_record
import hub/send_support
import hub/support
import mcp_calls
import mcp_hub
import mcp_preview
import person_autonomy.{
  type Mode, AgentDecides, AskAboutAll, AskMe, Full, Limited, Yolo,
}
import pog
import rights
import storage
import wisp/simulate

/// A hub at full autonomy with one server: `find` is marked `allow`, `drop` `ask`.
fn full(run: fn(Hub) -> Nil) -> Nil {
  use hub <- tools_support.hub_at(autonomy.Full, tools_support.Works, fn(_) {
    Nil
  })
  support.empty_queue(hub.database)
  run(hub)
}

fn examples(hub: Hub) -> List(policy_decision.Example) {
  [hub.server <> "/find", hub.server <> "/drop", "send"]
  |> list.map(Example("local", None, _))
}

fn stricter(hub: Hub, approver: String) -> policy_preview.Draft {
  Draft(
    autonomy: Some(autonomy.Read),
    rules: [Rule(hub.server <> "/find", [approver])],
    servers: [],
    examples: examples(hub),
  )
}

fn preview(hub: Hub, draft: policy_preview.Draft) -> policy_preview.Preview {
  let assert Ok(found) = policy_preview.run(hub.context, draft, "local")
  found
}

fn after(found: policy_preview.Preview) -> List(policy_decision.Decision) {
  list.map(found.rows, fn(row) { row.after })
}

/// The hub as it is once the draft of `stricter` is written.
fn applied(hub: Hub, approver: String, run: fn(Hub) -> Nil) -> Nil {
  let tool = hub.server <> "/find"
  let assert Ok(Nil) =
    approval_rules.put(
      hub.database,
      tool:,
      approvers: [approver],
      person: "local",
    )
  use <- exception.defer(fn() {
    let assert Ok(_) = approval_rules.remove(hub.database, tool)
  })
  let assert Some(mcp) = hub.context.mcp
  let catalog = autonomy.catalog(hub.database, autonomy.Read)
  let context =
    Context(
      ..hub.context,
      autonomy: autonomy.Read,
      mcp: Some(McpTools(..mcp, catalog:)),
    )
  run(tools_support.Hub(..hub, context:))
}

/// The mode of the local user, until the end of the test.
fn in_mode(hub: Hub, mode: Mode, run: fn() -> Nil) -> Nil {
  let choose = fn(mode) {
    let assert Ok(Nil) = autonomy_store.choose_mode(hub.database, "local", mode)
    Nil
  }
  choose(mode)
  use <- exception.defer(fn() { choose(Limited) })
  run()
}

pub fn a_call_meets_what_the_preview_said_test() -> Nil {
  use hub <- full
  use <- in_mode(hub, Full)
  let name = support.fresh("Ann")
  let ann = company_people.someone(hub.database, name).id
  let found = preview(hub, stricter(hub, ann))
  assert dict.get(found.names, ann)
    == Ok(name <> " (" <> string.slice(ann, 0, 8) <> ")")
  assert list.map(found.rows, fn(row) { row.before })
    == [
      Decision(Allow, ByMark, [], []),
      Decision(Allow, ByLevel, [], []),
      Decision(Allow, ByLevel, [], []),
    ]
  assert after(found)
    == [
      Decision(Ask, ByRule, [ann], []),
      Decision(Ask, ByLevel, ["local"], []),
      Decision(Ask, ByLevel, ["local"], []),
    ]

  use hub <- applied(hub, ann)
  let arguments = "{\"id\":7}"
  let #(_, turn) = send_support.claimed(hub.context)
  assert tools_support.call(hub, turn, "c1", "find", arguments)
    == send_support.waiting
  let #(_, turn) = send_support.claimed(hub.context)
  assert tools_support.call(hub, turn, "c1", "drop", arguments)
    == send_support.waiting
  let #(_, turn) = send_support.claimed(hub.context)
  assert send_support.send(hub.context, turn, "c1", send_support.arguments)
    == send_support.waiting
  assert tools_support.sends(hub) == 0

  let now = preview(hub, Draft(None, [], [], examples(hub)))
  assert list.map(now.rows, fn(row) { row.before }) == after(found)
  assert now.revision != found.revision
}

/// What real calls of the local user meet, each in a new conversation.
fn met(hub: Hub) -> List(policy_decision.Verdict) {
  let verdict = fn(reply) {
    case reply == send_support.waiting {
      True -> Ask
      False -> Allow
    }
  }
  let tool = fn(name) {
    let #(_, turn) = send_support.claimed(hub.context)
    verdict(tools_support.call(hub, turn, "c1", name, "{\"id\":7}"))
  }
  let #(_, turn) = send_support.claimed(hub.context)
  let sent = send_support.send(hub.context, turn, "c1", send_support.arguments)
  [tool("find"), tool("drop"), verdict(sent)]
}

// One test for each mode: every scenario runs real calls, and all of them
// together do not fit into the time of one test on a busy machine.
pub fn a_preview_counts_the_settings_in_limited_mode_test() -> Nil {
  counts_the_settings(Limited)
}

pub fn a_preview_counts_the_settings_in_full_mode_test() -> Nil {
  counts_the_settings(Full)
}

pub fn a_preview_counts_the_settings_in_yolo_mode_test() -> Nil {
  counts_the_settings(Yolo)
}

fn counts_the_settings(mode: Mode) -> Nil {
  use hub <- full
  let agrees = fn() {
    let found = preview(hub, Draft(None, [], [], examples(hub)))
    let shown = list.map(found.rows, fn(row) { row.before })
    assert list.map(shown, fn(one) { one.verdict }) == met(hub)
    shown
  }
  use mark <- list.each(["ask", "ask_alone"])
  tools_support.publish(hub, tools_support.text(mark))
  use <- in_mode(hub, mode)
  let _ = agrees()
  // A rule of the person for one tool wins over the mode, both ways.
  use #(name, value, verdict) <- list.each([
    #(hub.server <> "/find", AskMe, Ask),
    #(hub.server <> "/drop", AgentDecides, Allow),
    #("send", AskMe, Ask),
    #("send", AgentDecides, Allow),
  ])
  let set = fn(value) {
    let assert Ok(Nil) =
      autonomy_store.set_tool(hub.database, "local", name, value)
    Nil
  }
  set(Some(value))
  use <- exception.defer(fn() { set(None) })
  let assert [find, drop, send] = agrees()
  let decision = case name {
    "send" -> send
    _ ->
      case value {
        AskMe -> find
        AgentDecides -> drop
      }
  }
  assert decision.verdict == verdict
  assert verdict == Allow || decision == Decision(Ask, ByPerson, ["local"], [])
}

/// A recent call is decided for the conversation that it was made in.
pub fn a_recent_call_follows_the_mode_of_its_conversation_test() -> Nil {
  use hub <- full
  use <- in_mode(hub, Full)
  let called = fn() {
    let #(session, turn) = send_support.claimed(hub.context)
    let assert #(200, _) = tools_support.call(hub, turn, "c1", "drop", "{}")
    session
  }
  let careful = called()
  let _ = called()
  assert tools_support.sends(hub) == 2
  let assert Ok(Nil) =
    autonomy_store.set_conversation(
      hub.database,
      "local",
      careful,
      Some(person_autonomy.Conversation(AskAboutAll, None)),
    )
  let example = Some(Example("local", None, hub.server <> "/drop"))
  let found = preview(hub, Draft(None, [], [], []))
  let asks = Decision(Ask, ByPerson, ["local"], [])
  let goes = Decision(Allow, ByLevel, [], [])
  let rows = list.filter(found.rows, fn(row) { row.example == example })
  assert list.length(rows) == 2
  assert list.contains(rows, Row(example, False, asks, asks))
  assert list.contains(rows, Row(example, False, goes, goes))
}

/// The automatic approver never answers for a person who asked to be asked.
pub fn who_asks_to_be_asked_has_no_automatic_approver_test() -> Nil {
  use hub <- full
  use <- in_mode(hub, Full)
  let ann = company_people.someone(hub.database, "Ann").id
  let tool = hub.server <> "/find"
  let rule = Rule(tool, [ann, approval_rules.automatic])
  let asked = fn() {
    let draft = Draft(None, [rule], [], [Example("local", None, tool)])
    let assert [one] = after(preview(hub, draft))
    one.approvers
  }
  assert list.contains(asked(), approval_rules.automatic)
  let set = fn(value) {
    let assert Ok(Nil) =
      autonomy_store.set_tool(hub.database, "local", tool, value)
    Nil
  }
  set(Some(AskMe))
  use <- exception.defer(fn() { set(None) })
  assert asked() == [ann]
}

pub fn a_server_that_is_switched_off_or_narrowed_is_a_no_test() -> Nil {
  use hub <- full
  let tool = hub.server <> "/find"
  let change = fn(switch, audience) {
    let change = mcp_preview.Change(hub.server, switch, audience, None)
    let examples = [Example("local", None, tool)]
    after(preview(hub, Draft(None, [], [change], examples)))
  }
  assert change(Some(mcp_hub.off), None)
    == [Decision(Deny, policy_decision.NoServer, [], [])]
  assert change(None, Some(mcp_hub.only_teams(["team/nobody"])))
    == [Decision(Deny, policy_decision.NotForThem, [], [])]

  let assert Some(mcp) = hub.context.mcp
  let switch = fn(to) {
    let assert Ok(Nil) =
      mcp_hub.switch_server(
        mcp.catalog,
        scope: "company",
        name: hub.server,
        to:,
        person: "local",
      )
    Nil
  }
  switch(mcp_hub.off)
  use <- exception.defer(fn() { switch(mcp_hub.on) })
  let #(_, turn) = send_support.claimed(hub.context)
  let said =
    send_support.content(tools_support.call(hub, turn, "c1", "find", "{}"))
  assert string.contains(said, "there is no such tool")
  assert tools_support.sends(hub) == 0
}

pub fn a_question_that_nobody_can_answer_is_still_asked_test() -> Nil {
  use hub <- full
  let tool = hub.server <> "/find"
  let assert Ok(Nil) =
    approval_rules.put(
      hub.database,
      tool:,
      approvers: ["gone"],
      person: "local",
    )
  use <- exception.defer(fn() {
    let assert Ok(_) = approval_rules.remove(hub.database, tool)
  })
  let lifted = Draft(None, [Rule(tool, [])], [], [Example("local", None, tool)])
  let assert [Row(_, True, before, after)] = preview(hub, lifted).rows
  assert before == Decision(Ask, ByRule, ["gone"], [policy_decision.NoApprover])
  assert after == Decision(Allow, ByMark, [], [])
  let #(_, turn) = send_support.claimed(hub.context)
  assert tools_support.call(hub, turn, "c1", "find", "{}")
    == send_support.waiting
  let id = send_record.request_id(turn.id, "c1")
  let assert Ok(Some(question)) = approvals.find_question(hub.database, id)
  assert question.state == approvals.Open
  assert approval_rules.asked_of(hub.database, id) == Ok(["gone"])
  assert tools_support.sends(hub) == 0
}

pub fn send_without_a_receiver_is_a_no_test() -> Nil {
  use hub <- full
  let context = Context(..hub.context, send: None)
  let draft = Draft(None, [], [], [Example("local", None, "send")])
  let assert Ok(found) = policy_preview.run(context, draft, "local")
  assert after(found) == [Decision(Deny, policy_decision.NoTool, [], [])]
}

pub fn only_a_person_who_may_be_written_into_a_rule_is_named_test() -> Nil {
  use hub <- full
  let draft = Draft(None, [Rule("send", ["gone"])], [], [])
  assert policy_preview.run(hub.context, draft, "local")
    == Error(policy_preview.Invalid("approvers"))
}

/// An approved `send` leaves no call behind, so a new level asks about one.
pub fn a_new_level_previews_send_without_a_call_of_it_test() -> Nil {
  use hub <- full
  // Other tests may have sent some.
  let assert Ok(_) =
    pog.query("delete from mcp_calls.call where tool = 'send'")
    |> pog.execute(hub.database)
  use <- in_mode(hub, Full)
  let found = preview(hub, Draft(Some(autonomy.Read), [], [], []))
  let send = Some(Example("local", None, "send"))
  assert list.any(found.rows, fn(row) { row.example == send && row.changed })
}

/// A list of calls is no call of a tool.
pub fn a_list_of_calls_is_no_example_test() -> Nil {
  use hub <- full
  let #(session, turn) = send_support.claimed(hub.context)
  let assert Ok(_) =
    mcp_calls.start_call(
      hub.database,
      turn_id: turn.id,
      call_id: "c1",
      tool: "call_tools",
      arguments: "{}",
      session_id: session,
      address: None,
      place: None,
      plan: None,
      limit: None,
    )
  let found = preview(hub, Draft(None, [], [], []))
  assert !string.contains(string.inspect(found.rows), "call_tools")
}

/// A key of a team belongs to nobody in the company, and its calls work.
pub fn the_principal_of_a_key_is_decided_like_a_person_test() -> Nil {
  use hub <- full
  let example = Example("service-1", None, "send")
  let draft = Draft(None, [], [], [example])
  let assert [Row(_, False, before, _)] = preview(hub, draft).rows
  assert before == Decision(Allow, ByLevel, [], [])
}

/// A pool whose every transaction only reads, so that a write fails.
fn read_only(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(pool) = storage.pool(process.new_name("read_only"), url, 1)
  let assert Ok(started) =
    pool
    |> pog.connection_parameter("default_transaction_read_only", "on")
    |> pog.start
  run(started.data)
  process.send_exit(started.pid)
}

pub fn a_preview_writes_nothing_and_takes_no_argument_test() -> Nil {
  use hub <- full
  let secret = support.fresh("secret")
  let #(_, turn) = send_support.claimed(hub.context)
  let assert #(200, _) =
    tools_support.call(hub, turn, "c1", "find", "{\"id\":\"" <> secret <> "\"}")
  assert tools_support.sends(hub) == 1

  use database <- read_only
  let assert Error(_) =
    approval_rules.put(database, tool: "send", approvers: ["a"], person: "a")
  let assert Some(mcp) = hub.context.mcp
  let mcp = McpTools(..mcp, keys: tools_support.keys(database))
  // `support.hub` writes the budget, so it is built on the other pool.
  let built = context.build(database, support.configuration(), None)
  let context = Context(..built, mcp: Some(mcp), send: hub.context.send)
  let off = mcp_preview.Change(hub.server, Some(mcp_hub.off), None, None)
  let draft = Draft(Some(autonomy.Read), [Rule("send", [])], [off], [])
  let assert Ok(found) = policy_preview.run(context, draft, "local")
  // The call above is an example without being named.
  let tool = hub.server <> "/find"
  let assert Ok(Row(_, _, _, after)) =
    list.find(found.rows, fn(row) {
      row.example == Some(Example("local", None, tool))
    })
  assert after.verdict == Deny
  assert !string.contains(string.inspect(found), secret)
  assert tools_support.sends(hub) == 0
}

pub fn a_server_that_the_reader_may_not_see_has_no_name_test() -> Nil {
  use database <- support.with_database
  use admin <- company_people.with_administrator(database)
  use hub <- full
  let member = company_people.someone(database, "Member").id
  let team_name = company_people.team_of(database, admin, member)
  let team = "team/" <> team_name
  let server = support.fresh("own")
  let tool = server <> "/find"
  let assert Ok(_) =
    mcp_hub.publish_server(
      mcp_hub.catalog(database),
      scope: team,
      name: server,
      body: tools_support.text("ask"),
      person: member,
    )
  // A call of the member, as one that was let through is kept.
  let #(session, turn) = send_support.claimed(hub.context)
  let assert Ok(_) =
    mcp_calls.start_call(
      database,
      turn_id: turn.id,
      call_id: "c1",
      tool:,
      arguments: "{}",
      session_id: session,
      address: None,
      place: None,
      plan: None,
      limit: None,
    )
  let assert Ok(_) =
    rights.open_team_session(
      rights.postgres(database),
      person: member,
      team: team_name,
      name: session,
      new_id: session,
    )
  let context = hub.context
  let call = Example(member, Some(team), tool)
  let row = fn(draft, viewer) {
    let assert Ok(found) = policy_preview.run(context, draft, viewer)
    list.filter(found.rows, fn(row) {
      row.example == None || row.example == Some(call)
    })
  }
  let allow = Decision(Allow, ByMark, [], [])
  // Naming the server in the draft does not uncover it.
  let off = mcp_preview.Change(server, Some(mcp_hub.off), None, None)
  assert policy_preview.run(context, Draft(None, [], [off], []), admin)
    == Error(policy_preview.Invalid("servers"))
  let recent = Draft(None, [], [], [])
  assert list.contains(row(recent, admin), Row(None, False, allow, allow))
  // Nor may it be asked about, on or off.
  let named = Draft(None, [], [], [call])
  assert policy_preview.run(context, named, admin)
    == Error(policy_preview.Invalid("examples"))
  // Nor may a rule of the draft be about it: it reads like one that is not
  // there.
  let ruled = fn(rule_tool) {
    let draft = Draft(None, [Rule(rule_tool, [admin])], [], [])
    let assert Ok(found) = policy_preview.run(context, draft, admin)
    #(found.rows, found.gaps)
  }
  let #(hidden_rows, hidden_gaps) = ruled(tool)
  let #(rows, _) = ruled(server <> "-not/find")
  assert hidden_rows == rows
  assert list.contains(hidden_gaps, policy_examples.UnknownTool(tool))
  let own = Draft(None, [], [], [Example(admin, None, tool)])
  assert policy_preview.run(context, own, admin)
    == Error(policy_preview.Invalid("examples"))
  // Its own people see it.
  assert row(named, member) == [Row(Some(call), False, allow, allow)]
  let assert Ok(_) =
    mcp_hub.switch_server(
      mcp_hub.catalog(database),
      scope: team,
      name: server,
      to: mcp_hub.off,
      person: member,
    )
  assert policy_preview.run(context, named, admin)
    == Error(policy_preview.Invalid("examples"))
  let assert Ok(found) = policy_preview.run(context, recent, admin)
  assert !string.contains(string.inspect(found.rows), server)
}

fn ask(context: Context, browser: Browser, body: json.Json) -> #(Int, String) {
  let request =
    api_session_support.ask(browser, Post, "/api/v1/policy-preview")
    |> api_session_support.with_key(browser.form_key)
    |> simulate.json_body(body)
  let answer = api_session_support.answer(context, request)
  #(answer.status, simulate.read_body(answer))
}

pub fn only_an_administrator_previews_test() -> Nil {
  use database <- support.with_database
  let receiver = gateway.Gateway("http://receiver/send", fn(_) { Ok("sent") })
  let plain =
    Context(
      ..support.hub(database, None),
      autonomy: autonomy.Full,
      send: Some(receiver),
    )
  let #(context, admin, id) = api_session_support.company(plain, "Admin")
  let #(others, bob, bob_id) = api_session_support.company(plain, "Bob")
  let assert Ok(Nil) = autonomy_store.choose_mode(database, bob_id, Full)
  let body =
    json.object([
      #(
        "rules",
        json.preprocessed_array([
          json.object([
            #("tool", json.string("send")),
            #("approvers", json.array([bob_id], json.string)),
          ]),
        ]),
      ),
      #(
        "examples",
        json.preprocessed_array([
          json.object([
            #("person", json.string(bob_id)),
            #("tool", json.string("send")),
          ]),
        ]),
      ),
    ])
  assert ask(others, bob, body) == #(403, "{\"error\":\"forbidden\"}")
  use <- company_people.appointed(database, id)
  let before = action_log_support.mark(database)
  let assert #(200, found) = ask(context, admin, body)
  assert string.contains(found, "\"changed\":true")
  assert string.contains(found, "\"decision\":\"ask\",\"reason\":\"rule\"")
  let assert [entry] =
    action_log_support.after(database, before)
    |> action_log_support.named("policy.previewed")
  assert entry.action.actor == audit.Person(id)
  let assert Ok(rules) = approval_rules.list(database)
  assert !list.any(rules, fn(rule) { rule.tool == "send" })
  let wrong = fn(name, value) {
    ask(context, admin, json.object([#(name, value)]))
  }
  assert wrong("autonomy", json.string("some"))
    == #(422, "{\"error\":\"invalid_autonomy\"}")
  assert wrong(
      "servers",
      json.preprocessed_array([
        json.object([
          #("name", json.string("crm")),
          #("text", json.string("{}")),
        ]),
      ]),
    )
    == #(422, "{\"error\":\"invalid_text\"}")
}
