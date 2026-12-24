//// Find, describe and call the tools of MCP servers, with a stand-in for the
//// gateway that counts what it sends.

import approvals
import audit
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option
import gleam/string
import hub/action_log_support
import hub/context.{Context}
import hub/mcp/tools_support.{
  Breaks, Down, Works, allowed, call, hub, publish, sends, text,
}
import hub/send_record
import hub/send_support.{claimed, content, waiting}
import hub/support
import sessions

const unknown = "outcome unknown"

fn state(reply: #(Int, String)) -> String {
  let assert #(200, body) = reply
  support.text_of(body, "state")
}

fn ask(hub: tools_support.Hub, turn, action, field, value) {
  support.call(hub.context, turn, turn.token, action, "k", [
    #(field, json.string(value)),
  ])
}

pub fn a_tool_is_found_described_and_called_test() {
  use hub <- hub(Works)
  let #(_, turn) = claimed(hub.context)
  let found = content(ask(hub, turn, "find-tools", "text", "find a customer"))
  let line = hub.server <> "/find: Finds a customer"
  assert string.contains(found, line)
  assert string.contains(
    found,
    hub.server <> "/drop (a person has to allow each call): Deletes a customer",
  )
  // The schemas come one at a time.
  assert !string.contains(found, "object")
  let describe = ask(hub, turn, "describe-tool", "tool", _)
  assert content(describe(hub.server <> "/find"))
    == line <> "\nJSON schema of the arguments: {\"type\":\"object\"}"
  assert string.contains(content(describe("nobody/find")), "no such tool")
  assert content(call(hub, turn, "c1", "find", "{\"id\":7}")) == "worked"
  assert sends(hub) == 1
}

pub fn a_call_without_a_question_is_sent_once_test() {
  use hub <- hub(Works)
  let #(_, turn) = claimed(hub.context)
  let before = action_log_support.mark(hub.db)
  assert content(call(hub, turn, "c1", "find", "{\"b\":1,\"a\":2}")) == "worked"
  assert content(call(hub, turn, "c1", "find", "{\"a\":2, \"b\":1}"))
    == "worked"
  assert string.contains(
    content(call(hub, turn, "c1", "find", "{}")),
    "other arguments",
  )
  assert string.contains(
    content(call(hub, turn, "c2", "find", "[]")),
    "JSON object",
  )
  assert sends(hub) == 1
  let assert [called] =
    action_log_support.after(hub.db, before)
    |> action_log_support.named("mcp.called")
  assert called.action.outcome == audit.Done
  // The tool may be gone; what became of the call does not change.
  publish(hub, string.replace(text("ask"), "\"find\"", "\"look\""))
  assert content(call(hub, turn, "c1", "find", "{\"a\":2,\"b\":1}")) == "worked"
  assert string.contains(
    content(call(hub, turn, "c3", "find", "{}")),
    "not sent: there is no such tool",
  )
  assert sends(hub) == 0
}

pub fn a_lost_answer_is_not_asked_for_again_test() {
  use hub <- hub(Breaks)
  let #(_, turn) = claimed(hub.context)
  assert state(call(hub, turn, "c1", "find", "{}")) == "unknown"
  assert state(call(hub, turn, "c1", "find", "{}")) == "unknown"
  assert sends(hub) == 1
}

pub fn a_yes_gives_one_send_through_the_gateway_test() {
  use hub <- hub(Works)
  let before = action_log_support.mark(hub.db)
  let #(_, turn) = allowed(hub, "c1", "{\"id\":7}")
  assert sends(hub) == 0
  assert content(call(hub, turn, "c1", "drop", "{\"id\":7}")) == "worked"
  assert content(call(hub, turn, "c1", "drop", "{\"id\":7}")) == "worked"
  assert sends(hub) == 1
  let names =
    action_log_support.after(hub.db, before)
    |> action_log_support.targeting(send_record.request_id(turn.id, "c1"))
    |> list.map(fn(entry) { entry.action.name })
  assert list.filter(names, string.starts_with(_, "send."))
    == ["send.started", "send.finished"]
}

pub fn a_person_sees_what_will_be_sent_test() {
  use hub <- hub(Works)
  let #(session, turn) = claimed(hub.context)
  assert call(hub, turn, "c1", "drop", "{\"z\":1, \"a\":\"x\"}") == waiting
  let assert #(200, _) = send_support.wait(hub.context, turn)
  let assert [card] = send_support.cards(hub.context, session)
  assert card.arguments == "{\"a\":\"x\",\"z\":1}"
  assert string.contains(
    content({
      let #(_, turn) = claimed(hub.context)
      call(hub, turn, "c1", "drop", "{\"a\":\"\u{202E}x\"}")
    }),
    "invisible",
  )
  assert sends(hub) == 0
}

pub fn a_lost_answer_after_a_yes_is_unknown_test() {
  use hub <- hub(Breaks)
  let #(_, turn) = allowed(hub, "c1", "{}")
  let reply = call(hub, turn, "c1", "drop", "{}")
  assert state(reply) == "unknown"
  assert string.contains(content(reply), unknown)
  assert state(call(hub, turn, "c1", "drop", "{}")) == "unknown"
  assert sends(hub) == 1
}

/// When the gateway asked nobody, nothing was sent, and nothing will be: a late
/// question of the gateway gets a no.
pub fn a_yes_that_the_gateway_did_not_use_is_over_test() {
  use hub <- hub(Down)
  let #(_, turn) = allowed(hub, "c1", "{}")
  assert content(call(hub, turn, "c1", "drop", "{}"))
    == "not sent: the gateway did not answer"
  assert content(call(hub, turn, "c1", "drop", "{}"))
    == "not sent: the gateway did not answer"
  let assert Ok(question) =
    approvals.find_question(hub.db, send_record.request_id(turn.id, "c1"))
  let assert option.Some(question) = question
  assert question.state == approvals.Used
  assert sends(hub) == 0
}

pub fn of_twenty_equal_calls_one_is_sent_test() {
  use hub <- hub(Works)
  let #(_, turn) = allowed(hub, "c1", "{}")
  let answers = process.new_subject()
  list.repeat(Nil, 20)
  |> list.each(fn(_) {
    use <- process.spawn
    process.send(answers, call(hub, turn, "c1", "drop", "{}"))
  })
  let seen =
    list.repeat(Nil, 20)
    |> list.map(fn(_) {
      let assert Ok(answer) = process.receive(answers, 20_000)
      content(answer)
    })
  assert sends(hub) == 1
  assert list.all(seen, fn(text) {
    text == "worked" || string.contains(text, unknown)
  })
  // Whoever lost the race did not write its no over the answer.
  assert content(call(hub, turn, "c1", "drop", "{}")) == "worked"
}

pub fn a_stopped_turn_uses_no_yes_test() {
  use hub <- hub(Works)
  let #(session_id, turn) = allowed(hub, "c1", "{}")
  let assert Ok(_) =
    sessions.stop_turn(hub.context.turns, session_id:, turn_id: turn.id)
  let assert #(409, _) = call(hub, turn, "c1", "drop", "{}")
  assert sends(hub) == 0
}

pub fn without_a_gateway_there_are_no_tools_test() {
  use hub <- hub(Works)
  let #(_, turn) = claimed(hub.context)
  let without =
    tools_support.Hub(..hub, context: Context(..hub.context, mcp: option.None))
  assert ask(without, turn, "find-tools", "text", "customer")
    == #(403, "{\"error\":\"tool_denied\"}")
  let #(_, turn) = claimed(without.context)
  // The token of the turn does not name them.
  assert ask(hub, turn, "find-tools", "text", "customer")
    == #(403, "{\"error\":\"tool_denied\"}")
}
