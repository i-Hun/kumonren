//// Only a live personal turn with both MCP tools may reconcile a pinned task.

import approvals
import change_github
import change_revision.{Revision}
import gleam/bit_array
import gleam/crypto
import gleam/dynamic/decode
import gleam/json
import gleam/option.{None, Some}
import gleam/string
import hub/approval_api
import hub/autonomy
import hub/company_people
import hub/context.{type Context, Context}
import hub/mcp/tools_support.{type Hub, Works}
import hub/message_intake
import hub/operator
import hub/send_support
import hub/support.{type Turn}
import identity
import simplifile
import task_changes

pub fn change(
  context: Context,
  turn: Turn,
  fields: List(#(String, json.Json)),
) -> #(Int, String) {
  support.call(context, turn, turn.token, "task-change", "change", fields)
}

const denied = #(403, "{\"error\":\"tool_denied\"}")

pub fn a_turn_without_mcp_cannot_read_a_change_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let #(_, turn) = send_support.claimed(context)
  assert change(context, turn, []) == denied
}

pub fn both_calls_must_be_granted_to_the_personal_agent_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let context = hub.context
  let #(_, turn) = send_support.claimed(context)
  let assert Ok(grant) =
    identity.verify_turn_token(
      context.turn_key,
      context.clock,
      turn.token,
      turn.id,
    )
  let read = fn(tools, written_agent) {
    let assert Ok(token) =
      identity.issue_turn_token(
        context.turn_key,
        context.clock,
        identity.Grant(..grant, tools:, written_agent:),
        60,
      )
    change(context, support.Turn(..turn, token:), [])
  }
  assert read(["call_tool"], None) == denied
  assert read(["call_tools"], None) == denied
  assert read(["call_tool", "call_tools"], Some("company/agent:1")) == denied
}

const conflict = #(409, "{\"error\":\"change_conflict\"}")

pub fn start(context: Context, person: String) -> #(String, Turn) {
  let name = support.fresh("session")
  let assert Ok(session) = context.conversations.open(person, name, name)
  let assert Ok(_) =
    context.accept_message(session, "request", "Compare " <> session, person)
  #(session, send_support.resume(context, session))
}

pub fn running(context: Context, turn: Turn) -> String {
  let task = fn(action, fields) {
    support.call(context, turn, turn.token, "tasks", action, [
      #("action", json.string(action)),
      ..fields
    ])
  }
  let assert #(200, body) = task("add", [#("title", json.string("Update"))])
  let assert Ok(id) = json.parse(body, decode.at(["task", "id"], decode.string))
  let assert #(200, _) = task("start", [#("task", json.string(id))])
  id
}

fn pin(
  hub: Hub,
  person: String,
  task: String,
  file: String,
) -> Result(String, operator.Failure) {
  let assert Ok(command) = operator.parse(["pin-change", person, task, file])
  operator.run(hub.database, command)
}

pub fn save(
  task: String,
  version: Int,
  state: String,
) -> List(#(String, json.Json)) {
  [
    #("task", json.string(task)),
    #("version", json.int(version)),
    #("state", json.string(state)),
  ]
}

pub const operation =
  "{\"owner\":\"shop\",\"repo\":\"prices\",\"repository_id\":42,\"base\":\"main\",\"base_sha\":\"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\",\"head_sha\":\"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\",\"pull\":0,\"workflows\":[99]}"

pub fn a_second_session_cannot_reset_pending_or_replace_a_bound_revision_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let person = company_people.someone(hub.database, "Owner").id
  let #(_, turn) = start(hub.context, person)
  let task = running(hub.context, turn)
  let board = "person/" <> person
  let assert Ok(_) = task_changes.pin(hub.database, board, task, operation)
  let #(_, other) = start(hub.context, person)
  let attempt = fn(version, state) {
    change(hub.context, other, save(task, version, state))
  }
  let pending = "{\"pending\":true}"
  let assert Ok(pin) = change_github.pin(task, operation)
  let reading = fn(rev) {
    change_revision.encode(task, operation, pin, rev, other.id, None)
  }
  let first = change_revision.first(7, pin)
  assert attempt(0, pending) == denied
  assert attempt(0, reading(first)) == denied
  let assert Ok(_) = task_changes.save(hub.database, board, task, 0, pending)
  assert attempt(1, "") == denied
  assert attempt(1, pending) == denied
  assert attempt(1, reading(change_revision.first(123, pin))) == denied
  let assert Ok(_) =
    task_changes.save(hub.database, board, task, 1, reading(first))
  let next =
    change_revision.advance(Revision(..first, interrupted: True), first.head)
  assert attempt(2, reading(Revision(..next, number: 8))) == denied
  assert attempt(2, reading(Revision(..next, generation: 3))) == denied
  let assert #(200, started) =
    change(hub.context, other, [
      #("start", json.bool(True)),
      ..save(task, 2, reading(next))
    ])
  assert support.text_of(started, "state") == reading(next)
  assert attempt(2, reading(first)) == conflict
  assert attempt(3, reading(first)) == denied
  assert attempt(3, pending) == denied
  let assert #(200, saved) = change(hub.context, other, [])
  assert support.text_of(saved, "state") == reading(next)
}

fn owner(body: String) -> Bool {
  let assert Ok(value) = json.parse(body, decode.at(["owner"], decode.bool))
  value
}

pub fn another_model_in_the_same_session_can_only_reconcile_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let person = company_people.someone(hub.database, "Owner").id
  let #(_, turn) = start(hub.context, person)
  let task = running(hub.context, turn)
  let assert Ok(_) =
    task_changes.pin(hub.database, "person/" <> person, task, operation)
  let assert Ok(grant) =
    identity.verify_turn_token(
      hub.context.turn_key,
      hub.context.clock,
      turn.token,
      turn.id,
    )
  let assert Ok(token) =
    identity.issue_turn_token(
      hub.context.turn_key,
      hub.context.clock,
      identity.Grant(..grant, model: "another"),
      60,
    )
  let assert #(200, seen) =
    change(hub.context, support.Turn(..turn, token:), [])
  assert support.text_of(seen, "task") == task
  assert !owner(seen)
}

pub fn only_the_operator_pins_and_the_turn_cannot_replace_the_operation_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let person = company_people.someone(hub.database, "Owner").id
  let #(_, turn) = start(hub.context, person)
  let task = running(hub.context, turn)
  let ask = change(hub.context, turn, _)
  assert ask([]) == conflict
  let file = "../../test/dependency_update/profile.json"
  let assert Ok(operation) = simplifile.read(file)
  let assert Ok(_) = pin(hub, person, task, file)
  let assert Error(_) =
    pin(hub, person, task, "../../test/dependency_update/recipe.json")
  let assert #(200, first) = ask([])
  assert support.text_of(first, "task") == task
  assert support.text_of(first, "operation") == operation
  assert support.text_of(first, "state") == ""
  assert owner(first)
  assert ask([#("operation", json.string("{}")), ..save(task, 0, "x")])
    == #(422, "{\"error\":\"invalid_body\"}")
  assert ask(save(task, 0, "observed")) == denied
  assert ask(save(task, 0, "{\"pending\":true}")) == denied
  assert ask(save(task, 1, "stale")) == conflict
  assert ask([]) == #(200, first)
  let #(_, other) = start(hub.context, person)
  let assert #(200, seen) = change(hub.context, other, [])
  assert !owner(seen)
  let #(_, stranger) =
    start(hub.context, company_people.someone(hub.database, "Other").id)
  assert change(hub.context, stranger, []) == conflict
  let disabled = Context(..hub.context, is_active: fn(_) { Ok(False) })
  assert change(disabled, turn, save(task, 1, "new"))
    == #(409, "{\"error\":\"turn_stopped\"}")
  assert change(hub.context, other, []) == #(200, seen)
}

fn plan_id(task: String, operation: String, lines: String) -> String {
  let bytes = <<task:utf8, 0, operation:utf8, 0, lines:utf8>>
  "change-"
  <> string.lowercase(
    bit_array.base16_encode(crypto.hash(crypto.Sha256, bytes)),
  )
}

pub fn dispatch(
  task: String,
  plan: String,
  lines: String,
) -> List(#(String, json.Json)) {
  [
    #("plan", json.string(plan)),
    #("lines", json.string(lines)),
    ..save(task, 0, "{\"pending\":true}")
  ]
}

pub fn request_plan(
  context: Context,
  turn: Turn,
  plan: String,
  lines: String,
) -> #(Int, String) {
  support.call(context, turn, turn.token, "send", "plan", [
    #("call_id", json.string(plan)),
    #("tool", json.string("call_tools")),
    #("arguments", json.string(lines)),
    #("whole", json.bool(True)),
  ])
}

pub fn approve(
  context: Context,
  session: String,
  person: String,
  turn: Turn,
  plan: String,
  lines: String,
) -> Turn {
  assert request_plan(context, turn, plan, lines) == send_support.waiting
  let assert #(200, _) = send_support.wait(context, turn)
  let assert Ok(Some(card)) = approval_api.card(context, turn.id)
  let answer =
    approval_api.Answer(person, session, turn.id, card.question.request_id)
  let assert Ok(_) =
    approval_api.settle(
      context,
      answer,
      approvals.Approve,
      card.question.action_digest,
    )
  send_support.resume(context, session)
}

pub fn an_approved_unrelated_plan_is_not_the_pinned_operation_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let context = hub.context
  let person = company_people.someone(hub.database, "Owner").id
  let #(session, turn) = start(context, person)
  let task = running(context, turn)
  let assert Ok(_) =
    task_changes.pin(hub.database, "person/" <> person, task, operation)
  let read = "{\"tool\":\"" <> hub.server <> "/find\",\"arguments\":{}}"
  let write =
    "{\"tool\":\"" <> hub.server <> "/drop\",\"arguments\":{\"id\":7}}"
  let check =
    "{\"tool\":\""
    <> hub.server
    <> "/find\",\"arguments\":{},\"expect\":{\"/status\":\"ok\"}}"
  let lines = string.join([read, check, check, read, write], "\n")
  let plan = plan_id(task, operation, lines)
  let proof = dispatch(task, plan, lines)
  let turn = approve(context, session, person, turn, plan, lines)
  assert change(context, turn, proof) == denied
  let assert #(200, "{\"state\":\"ready\",\"content\":\"in_order\"}") =
    request_plan(context, turn, plan, lines)
  assert change(context, turn, dispatch(task, plan, lines <> "\n")) == denied
  let assert Some(mcp) = context.mcp
  let free =
    context.McpTools(
      ..mcp,
      catalog: autonomy.catalog(hub.database, autonomy.Full),
    )
  assert change(Context(..context, mcp: Some(free)), turn, proof) == denied
  let #(second, other) = start(context, person)
  let other = approve(context, second, person, other, plan, lines)
  let assert #(200, "{\"state\":\"ready\",\"content\":\"in_order\"}") =
    request_plan(context, other, plan, lines)
  assert change(context, other, proof) == denied
  assert change(context, turn, proof) == denied
  assert tools_support.sends(hub) == 0
  // A trigger can reach even a running personal turn as a correction.
  let assert Ok(_) =
    context.accept_with_choice(
      session,
      "trigger",
      "Activity",
      person,
      message_intake.Automation(message_intake.Operator),
    )
  let assert #(200, seen) = change(context, turn, [])
  assert !owner(seen)
  assert change(context, turn, [
      #("plan", json.string(plan)),
      #("lines", json.string(lines)),
      ..save(task, 0, "again")
    ])
    == denied
  assert change(context, turn, []) == #(200, seen)
}

pub fn approval_for_another_operation_or_an_earlier_line_is_not_enough_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let context = hub.context
  let person = company_people.someone(hub.database, "Owner").id
  let #(session, turn) = start(context, person)
  let task = running(context, turn)
  let file = "../../test/dependency_update/profile.json"
  let assert Ok(operation) = simplifile.read(file)
  let assert Ok(_) = pin(hub, person, task, file)
  let read = "{\"tool\":\"" <> hub.server <> "/find\",\"arguments\":{}}"
  let write =
    "{\"tool\":\"" <> hub.server <> "/drop\",\"arguments\":{\"id\":8}}"
  let lines = read <> "\n" <> write
  let wrong = plan_id(task, operation <> " ", lines)
  let turn = approve(context, session, person, turn, wrong, lines)
  let assert #(200, "{\"state\":\"ready\",\"content\":\"\"}") =
    request_plan(context, turn, wrong, lines)
  assert change(context, turn, dispatch(task, wrong, lines)) == denied
  // Even a valid id must describe the exact text stored under it by call_tools.
  let changed = lines <> "\n"
  let mismatch = plan_id(task, operation, changed)
  let turn = approve(context, session, person, turn, mismatch, lines)
  let assert #(200, "{\"state\":\"ready\",\"content\":\"\"}") =
    request_plan(context, turn, mismatch, lines)
  assert change(context, turn, dispatch(task, mismatch, changed)) == denied
  let swapped = write <> "\n" <> read
  let plan = plan_id(task, operation, swapped)
  let turn = approve(context, session, person, turn, plan, swapped)
  let assert #(200, "{\"state\":\"ready\",\"content\":\"\"}") =
    request_plan(context, turn, plan, swapped)
  tools_support.publish(
    hub,
    string.replace(tools_support.text("ask"), "\"allow\"", "\"ask\""),
  )
  assert change(context, turn, dispatch(task, plan, swapped)) == denied
  let assert #(200, seen) = change(context, turn, [])
  assert support.text_of(seen, "state") == ""
}
