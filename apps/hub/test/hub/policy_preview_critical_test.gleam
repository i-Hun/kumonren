//// A draft of the Critical level agrees with the calls made under that level.

import approval_rules
import approvals
import audit
import gleam/dict
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/action_log_support
import hub/api_session_support.{type Browser}
import hub/autonomy
import hub/autonomy_api_support as settings
import hub/context.{type Context, Context, McpTools}
import hub/mcp/tools_support.{type Hub, Hub, Works}
import hub/named_memory_support as named
import hub/policy_decision.{Allow, Ask, ByLevel, ByPerson, Decision, Example}
import hub/policy_preview.{type Row, Draft}
import hub/send_record
import hub/send_support
import hub/support.{type Turn, Turn}

fn preview(context: Context, person: String, tool: String) -> Row {
  let example = Example(person, None, tool)
  let draft = Draft(Some(autonomy.Critical), [], [], [example])
  let assert Ok(found) = policy_preview.run(context, draft, person)
  let assert [row] = found.rows
  assert row.example == Some(example)
  row
}

fn claimed(context: Context, browser: Browser) -> Turn {
  let session = support.fresh("critical")
  let question = "Compare " <> session
  let request =
    api_session_support.message(browser, session, question)
    |> api_session_support.with_key(browser.form_key)
  let assert #(202, _) = support.send(context, request)
  let #(claim_key, body) = support.claim_until(context, question, 1000)
  Turn(
    id: support.text_of(body, "turn_id"),
    token: support.text_of(body, "token"),
    claim_key:,
  )
}

/// The same server under Critical, including the policy checked by the gateway.
fn critical(hub: Hub) -> Hub {
  let assert Some(mcp) = hub.context.mcp
  let catalog = autonomy.catalog(hub.database, autonomy.Critical)
  let context =
    Context(
      ..hub.context,
      autonomy: autonomy.Critical,
      mcp: Some(McpTools(..mcp, catalog:)),
    )
  tools_support.answering(Hub(..hub, context:), Works)
}

fn drop(hub: Hub, turn: Turn) -> #(Int, String) {
  tools_support.call(hub, turn, "c1", "drop", "{\"id\":7}")
}

pub fn critical_still_asks_about_a_tool_the_person_left_to_the_agent_test() -> Nil {
  use hub <- tools_support.hub_at(autonomy.Full, Works, fn(_) { Nil })
  tools_support.publish(hub, tools_support.text("ask_alone"))
  let #(context, browser, person) =
    api_session_support.company(hub.context, "Caller")
  let full = tools_support.answering(Hub(..hub, context:), Works)
  let critical = critical(full)
  let tool = hub.server <> "/drop"
  let required = Decision(Ask, ByLevel, [person], [])

  // With no override, Full already asks, but it is the person's default.
  let baseline = preview(full.context, person, tool)
  assert baseline.before == Decision(Ask, ByPerson, [person], [])
  assert baseline.after == required
  assert !baseline.changed
  list.each([full, critical], fn(hub) {
    let turn = claimed(hub.context, browser)
    assert drop(hub, turn) == send_support.waiting
    assert tools_support.sends(hub) == 0
  })

  // Save the permission while the installation lets the person choose.
  assert settings.set_aspect(full.context, browser, "final", "agent")
    == #(204, "")
  let overridden = preview(full.context, person, tool)
  assert overridden.before == Decision(Allow, ByLevel, [], [])
  assert overridden.after == required
  assert overridden.changed

  let turn = claimed(full.context, browser)
  assert send_support.content(drop(full, turn)) == "worked"
  assert tools_support.sends(full) == 1

  let turn = claimed(critical.context, browser)
  assert drop(critical, turn) == send_support.waiting
  assert tools_support.sends(critical) == 0
  let assert Ok(Some(question)) = approvals.open_question(hub.database, turn.id)
  assert question.tool == tool
  assert approval_rules.asked_of(hub.database, question.request_id)
    == Ok(overridden.after.approvers)
}

pub fn critical_leaves_an_ordinary_send_to_the_persons_settings_test() -> Nil {
  use hub <- send_support.hub(Ok("delivered"))
  let #(context, browser, person) =
    api_session_support.company(hub.context, "Sender")
  let full = Context(..context, autonomy: autonomy.Full)
  let critical = Context(..context, autonomy: autonomy.Critical)
  let baseline = preview(full, person, "send")
  assert baseline.before == Decision(Allow, ByLevel, [], [])
  assert baseline.after == baseline.before

  let turn = claimed(critical, browser)
  let reply = send_support.send(critical, turn, "c1", send_support.arguments)
  assert send_support.content(reply) == "delivered"
  let assert [body] = send_support.received(hub.sends)
  assert string.contains(body, send_support.arguments)

  assert settings.set_aspect(full, browser, "send", "ask") == #(204, "")
  let personal = preview(full, person, "send")
  assert personal.before == Decision(Ask, ByPerson, [person], [])
  assert personal.after == personal.before
  let turn = claimed(critical, browser)
  assert send_support.send(critical, turn, "c1", send_support.arguments)
    == send_support.waiting
  assert send_support.received(hub.sends) == []
}

pub fn an_unasked_action_records_the_critical_ceiling_test() -> Nil {
  use hub <- send_support.hub(Ok("delivered"))
  let context = Context(..hub.context, autonomy: autonomy.Critical)
  let #(turn, _) = named.start(context, None)
  let start = action_log_support.mark(context.database)
  let _ = named.remember(context, turn, support.fresh("fact"))
  let entries =
    action_log_support.after(context.database, start)
    |> action_log_support.named("agent.unasked")
    |> action_log_support.targeting(send_record.request_id(turn.id, "remember"))
  let assert [entry] = entries
  assert dict.get(entry.action.facts, "autonomy") == Ok(audit.Code("critical"))
}
