//// One yes for a plan: its calls go one by one, with the values of earlier
//// answers, and only while every answer is what the plan expects.

import approvals
import gleam/erlang/process
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/answer
import hub/approval_target
import hub/context.{type Context, Context}
import hub/mcp/tools_support.{type Hub, Breaks, Fails, Hub, Says}
import hub/send_record
import hub/send_support
import hub/support.{type Turn}
import hub/turn_progress_test as journal
import mcp_calls
import mcp_hub
import mcp_plans
import pog
import sessions
import turn_progress

const ready = #(200, "{\"state\":\"ready\",\"content\":\"in_order\"}")

/// Every tool answers with this address and status.
fn says(status: String) -> tools_support.Answers {
  let text = "{\"url\":\"http://x/1\",\"status\":\"" <> status <> "\"}"
  Says(
    "\"result\":{\"content\":[{\"type\":\"text\",\"text\":"
    <> json.to_string(json.string(text))
    <> "}]}",
  )
}

/// `drop` asks a person and `find` asks nobody.
fn line(hub: Hub, tool: String, note: String, rest: String) -> String {
  "{\"tool\":\""
  <> hub.server
  <> "/"
  <> tool
  <> "\",\"arguments\":{\"note\":\""
  <> note
  <> "\"}"
  <> rest
  <> "}"
}

/// A change, a check of what came of it and a message with the address.
fn plan(hub: Hub) -> List(String) {
  [
    line(hub, "drop", "save", ""),
    line(hub, "find", "tests", ",\"expect\":{\"/status\":\"good\"}"),
    line(hub, "drop", "see LINK", ",\"with\":{\"LINK\":\"1/url\"}"),
  ]
}

fn send(
  context: Context,
  turn: Turn,
  id: String,
  tool: String,
  text: String,
) -> #(Int, String) {
  support.call(context, turn, turn.token, "send", "call", [
    #("call_id", json.string(id)),
    #("tool", json.string(tool)),
    #("arguments", json.string(text)),
    #("whole", json.bool(True)),
  ])
}

fn allow(hub: Hub, turn: Turn, lines: List(String)) -> #(Int, String) {
  send(hub.context, turn, "c1", "call_tools", string.join(lines, "\n"))
}

/// The call of one line, as the engine makes it.
fn step(hub: Hub, turn: Turn, lines: List(String), number: Int) -> String {
  let assert Ok(text) = list.drop(lines, number - 1) |> list.first
  let id = "c1/" <> int.to_string(number)
  send(hub.context, turn, id, "call_tool", text) |> send_support.content
}

/// The person answers the one question about this plan.
fn decided(
  hub: Hub,
  lines: List(String),
  decision: String,
) -> #(String, Turn, String) {
  let #(session, turn) = send_support.claimed(hub.context)
  decide_for(hub, session, turn, lines, decision)
}

fn decide_for(
  hub: Hub,
  session: String,
  turn: Turn,
  lines: List(String),
  decision: String,
) -> #(String, Turn, String) {
  assert allow(hub, turn, lines) == send_support.waiting
  let assert #(200, _) = send_support.wait(hub.context, turn)
  let assert [card] = send_support.cards(hub.context, session)
  let assert #(200, _) =
    send_support.answer(hub.context, session, turn.id, card, decision)
  #(session, send_support.resume(hub.context, session), card.arguments)
}

/// What the person allowed for one call, letter by letter.
fn allowed(hub: Hub, turn: Turn, number: Int) -> option.Option(String) {
  let id = send_record.request_id(turn.id, "c1/" <> int.to_string(number))
  let assert Ok(found) = approvals.find_question(hub.database, id)
  option.map(found, fn(question) { approval_target.shown(question.arguments) })
}

const too_early = "not made: the call before it did not succeed"

pub fn each_ordered_call_has_its_own_window_and_only_a_new_return_advances_test() -> Nil {
  let entered = process.new_subject()
  let pause = fn(_) {
    let resume = process.new_subject()
    process.send(entered, resume)
    let assert Ok(Nil) = process.receive(resume, 10_000)
    Nil
  }
  use original <- tools_support.hub_that(says("good"), pause)
  let assert Some(tools) = original.context.mcp
  let mcp = Some(context.McpTools(..tools, timeout_ms: 1000))
  let hub = Hub(..original, context: Context(..original.context, mcp:))
  let fast = tools_support.answering(hub, says("good"))
  let lines = [
    line(hub, "drop", "save", ""),
    line(hub, "drop", "test", ",\"expect\":{\"/status\":\"good\"}"),
    line(hub, "drop", "see LINK", ",\"with\":{\"LINK\":\"1/url\"}"),
  ]
  let #(_, turn, _) = decided(hub, lines, "approve")
  journal.write(
    hub.context,
    turn,
    "dispatch",
    journal.start(
      "call_tools",
      "{\"calls\":\"plan\",\"answers\":\"out\",\"in_order\":true}",
    ),
  )
  assert allow(hub, turn, lines) == ready
  assert string.contains(step(fast, turn, lines, 1), "\"answer\"")
  let done = process.new_subject()
  let begin = fn(number) {
    process.spawn(fn() { process.send(done, step(hub, turn, lines, number)) })
    let assert Ok(resume) = process.receive(entered, 5000)
    resume
  }
  let complete = fn(resume) {
    process.send(resume, Nil)
    let assert Ok(answer) = process.receive(done, 5000)
    assert string.contains(answer, "\"answer\"")
    answer
  }
  let second = begin(2)
  process.sleep(650)
  journal.inspect(hub.context, turn, 2)
  assert turn_progress.warning(hub.database, turn.id) == Ok(None)
  let _ = complete(second)
  let third = begin(3)
  // More than one RPC window since row two, less than one since row three.
  process.sleep(450)
  journal.inspect(hub.context, turn, 2)
  assert turn_progress.warning(hub.database, turn.id) == Ok(None)
  // A repeated request cannot restart this row's deadline.
  let _ = step(fast, turn, lines, 3)
  process.sleep(650)
  journal.inspect(hub.context, turn, 2)
  let assert Ok(Some(turn_progress.Warning("mcp", _))) =
    turn_progress.warning(hub.database, turn.id)
  let last = complete(third)
  assert turn_progress.warning(hub.database, turn.id) == Ok(None)
  journal.inspect(hub.context, turn, 2)
  let assert Ok(Some(turn_progress.Warning("mcp", _))) =
    turn_progress.warning(hub.database, turn.id)
  assert step(hub, turn, lines, 3) == last
  let assert Ok(Some(_)) = turn_progress.warning(hub.database, turn.id)
  assert tools_support.sends(hub) == 3
}

pub fn one_yes_carries_a_plan_to_its_end_test() -> Nil {
  use hub <- tools_support.hub(says("good"))
  let lines = plan(hub)
  let #(session, turn, shown) = decided(hub, lines, "approve")
  // The person sees the checks too, and where the address comes from.
  assert string.replace(shown, hub.server, "crm")
    == "A plan of 3 calls, one after another. It ends when one of them fails.
1. crm/drop
   note: save
2. crm/find
   note: tests
   * goes on only if /status of the answer is \"good\"
   * needs no yes
3. crm/drop
   note: see LINK
   * LINK is /url of the answer to 1"
  assert allow(hub, turn, lines) == ready
  // The yes for the plan alone lets nothing go, and nothing goes before its turn.
  assert allowed(hub, turn, 1) == None
  assert step(hub, turn, lines, 3) == too_early
  assert step(hub, turn, lines, 2) == too_early
  assert tools_support.sends(hub) == 0
  let first = step(hub, turn, lines, 1)
  assert string.contains(first, "\"answer\"")
  assert step(hub, turn, lines, 3) == too_early
  assert string.contains(step(hub, turn, lines, 2), "\"answer\"")
  let last = step(hub, turn, lines, 3)
  assert string.contains(last, "\"answer\"")
  assert allowed(hub, turn, 3) == Some("{\"note\":\"see http://x/1\"}")
  assert tools_support.sends(hub) == 3
  // An engine that starts again finds what was done and sends nothing.
  assert allow(hub, turn, lines) == ready
  assert step(hub, turn, lines, 1) == first
  assert step(hub, turn, lines, 3) == last
  assert tools_support.sends(hub) == 0
  assert send_support.cards(hub.context, session) == []
  assert finish(hub, turn) == "The plan was carried out: 3 of 3 calls."
}

/// The agent says that all is done. The person reads that too, after this line of
/// the hub.
fn finish(hub: Hub, turn: Turn) -> String {
  let assert Ok(#(line, "All is done.")) =
    string.split_once(finish_as_said(hub, turn), "\n\n")
  string.replace(line, hub.server, "crm")
}

fn finish_as_said(hub: Hub, turn: Turn) -> String {
  let end = fn() {
    support.call(hub.context, turn, turn.token, "finish", "f", [
      #("answer", json.string("{\"text\":\"All is done.\"}")),
      #("private_draft", json.string("")),
    ])
  }
  assert end() == #(200, "{\"state\":\"done\",\"replayed\":false}")
  assert end() == #(200, "{\"state\":\"done\",\"replayed\":true}")
  let assert Ok(sessions.Done(answer:, ..)) =
    sessions.read_turn(hub.database, turn_id: turn.id)
  let assert Ok(text) = answer.personal(answer)
  text
}

pub fn a_failed_check_stops_the_plan_test() -> Nil {
  use hub <- tools_support.hub(says("bad"))
  let lines = plan(hub)
  let #(_, turn, _) = decided(hub, lines, "approve")
  assert allow(hub, turn, lines) == ready
  let _ = step(hub, turn, lines, 1)
  assert step(hub, turn, lines, 2)
    == "{\"error\":\"the check of the plan failed: /status is \\\"bad\\\" and not \\\"good\\\"\"}"
  assert step(hub, turn, lines, 3) == too_early
  assert allowed(hub, turn, 3) == None
  assert tools_support.sends(hub) == 2
  assert finish(hub, turn)
    == "The plan ended at call 2 of 3, crm/find: /status is \"bad\" and not \"good\". No later call was made."
}

pub fn an_error_of_a_tool_stops_the_plan_test() -> Nil {
  use hub <- tools_support.hub(Says(
    "\"result\":{\"isError\":true,\"content\":[{\"type\":\"text\",\"text\":\"no\"}]}",
  ))
  let lines = plan(hub)
  let #(_, turn, _) = decided(hub, lines, "approve")
  assert allow(hub, turn, lines) == ready
  assert step(hub, turn, lines, 1) == "{\"error\":\"the tool failed: no\"}"
  assert step(hub, turn, lines, 2) == too_early
  assert finish(hub, turn)
    == "The plan ended at call 1 of 3, crm/drop: the tool failed: no. No later call was made."
}

/// Nobody knows whether the first call was made, so the second one waits for a
/// new plan.
pub fn an_unknown_outcome_stops_the_plan_test() -> Nil {
  use hub <- tools_support.hub(Breaks)
  let lines = plan(hub)
  let #(session, turn, _) = decided(hub, lines, "approve")
  assert allow(hub, turn, lines) == ready
  assert string.starts_with(step(hub, turn, lines, 1), "outcome unknown")
  assert step(hub, turn, lines, 2) == too_early
  assert string.starts_with(step(hub, turn, lines, 1), "outcome unknown")
  assert tools_support.sends(hub) == 1
  assert finish(hub, turn)
    == "The plan ended at call 1 of 3, crm/drop: nobody knows whether it was made. No later call was made."
  let assert #(200, body) = support.read(hub.context, session)
  assert string.contains(body, "\"code\":\"outcome_unknown\"")
  assert string.contains(body, "\"kind\":\"plan\"")
}

pub fn a_call_that_was_not_sent_stops_the_plan_test() -> Nil {
  use hub <- tools_support.hub(Fails("no"))
  let lines = plan(hub)
  let #(_, turn, _) = decided(hub, lines, "approve")
  assert allow(hub, turn, lines) == ready
  assert string.starts_with(step(hub, turn, lines, 1), "not sent")
  assert step(hub, turn, lines, 2) == too_early
}

pub fn a_no_lets_nothing_of_the_plan_go_test() -> Nil {
  use hub <- tools_support.hub(says("good"))
  let lines = plan(hub)
  let #(_, turn, _) = decided(hub, lines, "deny")
  assert string.contains(
    send_support.content(allow(hub, turn, lines)),
    "the person denied",
  )
  // Nor for an engine that goes on.
  assert string.contains(step(hub, turn, lines, 1), "no yes that still counts")
  assert finish_as_said(hub, turn) == "All is done."
  assert tools_support.sends(hub) == 0
}

fn step_waits(hub: Hub, turn: Turn, lines: List(String), number: Int) -> Bool {
  let assert Ok(text) = list.drop(lines, number - 1) |> list.first
  let id = "c1/" <> int.to_string(number)
  send(hub.context, turn, id, "call_tool", text) == send_support.waiting
}

pub fn another_line_gets_no_yes_test() -> Nil {
  use hub <- tools_support.hub(says("good"))
  let lines = plan(hub)
  let #(_, turn, _) = decided(hub, lines, "approve")
  assert allow(hub, turn, lines) == ready
  let other = [line(hub, "drop", "all", "")]
  assert step(hub, turn, other, 1)
    == "not made: the file has changed since the plan was made"
  assert tools_support.sends(hub) == 0
}

pub fn a_refused_step_cannot_use_a_different_held_calls_answer_test() -> Nil {
  occupied_change("not the planned change")
}

pub fn even_the_same_change_outside_the_plan_is_not_its_first_step_test() -> Nil {
  occupied_change("save")
}

fn occupied_change(note: String) -> Nil {
  use hub <- tools_support.hub(says("good"))
  let arguments = "{\"note\":\"" <> note <> "\"}"
  let #(session, turn) = tools_support.allowed(hub, "c1/1", arguments)
  let earlier =
    send(hub.context, turn, "c1/1", "call_tool", line(hub, "drop", note, ""))
  assert string.contains(send_support.content(earlier), "\"answer\"")
  assert tools_support.sends(hub) == 1

  let lines = plan(hub)
  let #(_, turn, _) = decide_for(hub, session, turn, lines, "approve")
  assert allow(hub, turn, lines) == ready
  let first = step(hub, turn, lines, 1)
  let repeated = step(hub, turn, lines, 1)
  let check = step(hub, turn, lines, 2)
  let dependent = step(hub, turn, lines, 3)
  assert tools_support.sends(hub) == 0
  assert check == too_early
  assert dependent == too_early
  assert string.contains(first, "not sent")
  assert repeated == first
}

pub fn a_free_check_made_at_another_destination_cannot_unlock_a_change_test() -> Nil {
  use hub <- tools_support.hub(says("good"))
  let #(session, turn) = send_support.claimed(hub.context)
  let earlier =
    send(hub.context, turn, "c1/2", "call_tool", line(hub, "find", "tests", ""))
  assert string.contains(send_support.content(earlier), "\"answer\"")
  assert tools_support.sends(hub) == 1

  tools_support.move(hub)
  let lines = plan(hub)
  let #(_, turn, _) = decide_for(hub, session, turn, lines, "approve")
  assert allow(hub, turn, lines) == ready
  assert string.contains(step(hub, turn, lines, 1), "good")
  assert tools_support.sends(hub) == 1
  let check = step(hub, turn, lines, 2)
  let repeated = step(hub, turn, lines, 2)
  let dependent = step(hub, turn, lines, 3)
  assert tools_support.sends(hub) == 0
  assert dependent == too_early
  assert string.contains(check, "not sent")
  assert repeated == check
}

pub fn concurrent_spellings_of_one_plan_step_send_once_test() -> Nil {
  use hub <- tools_support.hub(says("good"))
  let assert [first, ..] as lines = plan(hub)
  let #(_, turn, _) = decided(hub, lines, "approve")
  assert allow(hub, turn, lines) == ready
  let replies = process.new_subject()
  let ids = ["c1/1", "c1/01", "c1/1"]
  list.each(ids, fn(id) {
    use <- process.spawn
    process.send(replies, send(hub.context, turn, id, "call_tool", first))
  })
  list.each(ids, fn(_) {
    let assert Ok(#(200, _)) = process.receive(replies, 20_000)
    Nil
  })
  assert tools_support.sends(hub) == 1
}

pub fn a_plan_cannot_grant_its_next_step_on_another_server_test() -> Nil {
  use hub <- tools_support.hub(says("good"))
  let lines = plan(hub)
  let #(_, turn, _) = decided(hub, lines, "approve")
  assert allow(hub, turn, lines) == ready
  assert string.contains(step(hub, turn, lines, 1), "good")
  assert string.contains(step(hub, turn, lines, 2), "good")
  assert tools_support.sends(hub) == 2
  tools_support.move(hub)
  let changed = step(hub, turn, lines, 3)
  assert tools_support.sends(hub) == 0
  assert string.contains(changed, "not sent")
}

pub fn a_plan_cannot_read_from_a_replacement_server_test() -> Nil {
  use hub <- tools_support.hub(says("good"))
  let lines = plan(hub)
  let #(_, turn, _) = decided(hub, lines, "approve")
  assert allow(hub, turn, lines) == ready
  assert string.contains(step(hub, turn, lines, 1), "good")
  assert tools_support.sends(hub) == 1
  tools_support.move(hub)
  let changed = step(hub, turn, lines, 2)
  assert tools_support.sends(hub) == 0
  assert string.contains(changed, "not sent")
}

pub fn a_stopped_turn_makes_no_more_of_the_plan_test() -> Nil {
  use hub <- tools_support.hub(says("good"))
  let lines = plan(hub)
  let #(session_id, turn, _) = decided(hub, lines, "approve")
  assert allow(hub, turn, lines) == ready
  assert string.contains(step(hub, turn, lines, 1), "good")
  assert string.contains(step(hub, turn, lines, 2), "good")
  let assert Ok(_) =
    sessions.stop_turn(hub.context.turns, session_id:, turn_id: turn.id)
  let assert Ok(text) = list.last(lines)
  let assert #(409, _) = send(hub.context, turn, "c1/3", "call_tool", text)
  assert tools_support.sends(hub) == 2
}

/// The yes lasts as long as the question could, from the answer on.
pub fn an_old_yes_stops_the_plan_test() -> Nil {
  use whole <- tools_support.hub(says("good"))
  let hub = Hub(..whole, context: Context(..whole.context, approval_seconds: 1))
  let lines = plan(hub)
  let #(_, turn, _) = decided(hub, lines, "approve")
  assert allow(hub, turn, lines) == ready
  process.sleep(1100)
  assert string.contains(step(hub, turn, lines, 1), "no yes that still counts")
  assert tools_support.sends(hub) == 0
  assert finish(hub, turn) == "The plan ended after 0 of 3 calls."
}

pub fn a_plan_that_cannot_be_made_asks_nobody_test() -> Nil {
  use hub <- tools_support.hub(says("good"))
  let #(_, turn) = send_support.claimed(hub.context)
  let said = fn(lines) { send_support.content(allow(hub, turn, lines)) }
  assert string.contains(
    said([
      line(hub, "find", "page", ""),
      line(hub, "drop", "to LINK", ",\"with\":{\"LINK\":\"1/url\"}"),
    ]),
    "comes from a call that asks nobody",
  )
  assert string.contains(
    said([line(hub, "drop", "a", ",\"expects\":{\"/status\":\"good\"}")]),
    "line 1 must be",
  )
  // What a person cannot see in a check is not shown to them.
  assert string.contains(
    said([line(hub, "drop", "a", ",\"expect\":{\"/a\\u200b\":\"good\"}")]),
    "invisible",
  )
}

/// What cannot be taken back is no part of a plan, not even alone.
pub fn a_tool_that_asks_alone_is_in_no_plan_test() -> Nil {
  use hub <- tools_support.hub(says("good"))
  tools_support.publish(hub, tools_support.text("ask_alone"))
  let #(_, turn) = send_support.claimed(hub.context)
  assert string.contains(
    send_support.content(
      allow(hub, turn, [
        line(hub, "drop", "a", ",\"expect\":{\"/status\":\"good\"}"),
      ]),
    ),
    "/drop cannot be taken back",
  )
}

/// A tool that begins to ask alone while the plan runs asks for itself.
pub fn a_yes_for_a_plan_is_none_for_a_tool_that_asks_alone_now_test() -> Nil {
  use hub <- tools_support.hub(says("good"))
  let lines = plan(hub)
  let #(_, turn, _) = decided(hub, lines, "approve")
  assert allow(hub, turn, lines) == ready
  tools_support.publish(hub, tools_support.text("ask_alone"))
  assert step_waits(hub, turn, lines, 1)
  assert tools_support.sends(hub) == 0
}

pub fn a_finished_call_requires_its_original_server_test() -> Nil {
  use hub <- tools_support.hub(says("good"))
  let lines = plan(hub)
  let #(_, turn, _) = decided(hub, lines, "approve")
  assert allow(hub, turn, lines) == ready
  let first = step(hub, turn, lines, 1)
  let second = step(hub, turn, lines, 2)
  assert step(hub, turn, lines, 1) == first
  assert step(hub, turn, lines, 2) == second
  assert tools_support.sends(hub) == 2
  let assert Ok(Nil) =
    mcp_hub.switch_server(
      mcp_hub.catalog(hub.database),
      scope: "company",
      name: hub.server,
      to: mcp_hub.off,
      person: "local",
    )
  assert string.contains(step(hub, turn, lines, 1), "no such tool")
  assert string.contains(step(hub, turn, lines, 2), "no such tool")
  assert string.contains(step(hub, turn, lines, 3), "no such tool")
  assert tools_support.sends(hub) == 0
}

/// The list transaction committed, but the hub stopped before asking the person.
pub fn a_missing_question_does_not_make_a_mixed_plan_free_test() -> Nil {
  use hub <- tools_support.hub(says("good"))
  let #(session, turn) = send_support.claimed(hub.context)
  let assert [_, check, ..] = plan(hub)
  let lines = [check, line(hub, "drop", "save", "")]
  let text = string.join(lines, "\n")
  let assert Ok(rows) = mcp_plans.read_lines(text)
  let tools =
    list.map(rows, fn(row) {
      let assert Ok(tool) =
        mcp_hub.describe_tool(
          mcp_hub.catalog(hub.database),
          scopes: ["company"],
          reference: row.tool,
        )
      #(row.tool, tool)
    })
  let assert Ok(mcp_calls.New) =
    mcp_calls.start_call(
      hub.database,
      turn_id: turn.id,
      call_id: "c1",
      tool: "call_tools",
      arguments: text,
      session_id: session,
      address: None,
      place: None,
      plan: None,
      limit: None,
    )
  let assert Ok(Nil) =
    mcp_plans.keep_plan(
      hub.database,
      turn_id: turn.id,
      list_id: "c1",
      lines: rows,
    )
  let assert Ok(Nil) =
    mcp_calls.finish_call(
      hub.database,
      turn_id: turn.id,
      call_id: "c1",
      result: "2\n" <> approval_target.routes(tools),
    )

  tools_support.move(hub)
  let early = step(hub, turn, lines, 1)
  let before = tools_support.sends(hub)
  tools_support.publish(hub, tools_support.text("ask"))
  let #(_, turn, _) = decide_for(hub, session, turn, lines, "approve")
  assert allow(hub, turn, lines) == ready
  let dependent = step(hub, turn, lines, 2)
  assert #(before, tools_support.sends(hub)) == #(0, 0)
  assert string.contains(early, "not sent")
  assert dependent == too_early
  assert allowed(hub, turn, 2) == None
  assert string.contains(step(hub, turn, lines, 1), "good")
  assert string.contains(step(hub, turn, lines, 2), "\"answer\"")
  assert tools_support.sends(hub) == 2
}

pub fn a_plan_that_only_reads_needs_nobody_test() -> Nil {
  use hub <- tools_support.hub(says("good"))
  let #(_, turn) = send_support.claimed(hub.context)
  let lines = [
    line(hub, "find", "a", ""),
    line(hub, "find", "b LINK", ",\"with\":{\"LINK\":\"1/url\"}"),
  ]
  assert allow(hub, turn, lines) == ready
  assert step(hub, turn, lines, 2) == too_early
  let first = step(hub, turn, lines, 1)
  let second = step(hub, turn, lines, 2)
  assert string.contains(first, "\"answer\"")
  assert string.contains(second, "\"answer\"")
  assert tools_support.sends(hub) == 2
  assert allow(hub, turn, lines) == ready
  assert step(hub, turn, lines, 1) == first
  assert step(hub, turn, lines, 2) == second
  assert tools_support.sends(hub) == 0
}

/// The minute until the next look is over, or, with `give_up_at` too, all of them.
fn hurry(hub: Hub, turn: Turn, columns: List(String)) -> Nil {
  use column <- list.each(columns)
  let assert Ok(_) =
    pog.query(
      "update mcp_calls.step set "
      <> column
      <> " = clock_timestamp() where turn_id = $1 and look_at is not null",
    )
    |> pog.parameter(pog.text(turn.id))
    |> pog.execute(hub.database)
  let assert Ok(_) =
    pog.query(
      "update sessions.turn set waiting_until = clock_timestamp() where turn_id = $1",
    )
    |> pog.parameter(pog.text(turn.id))
    |> pog.execute(hub.database)
  Nil
}

/// A change, tests that take a while and a message.
fn slow_plan(hub: Hub) -> List(String) {
  let assert [save, _, tell] = plan(hub)
  let while =
    ",\"while\":{\"/status\":[\"running\"]},\"minutes\":5,\"expect\":{\"/status\":\"good\"}"
  [save, line(hub, "find", "tests", while), tell]
}

/// No engine holds the turn between two looks, and nobody is asked again.
pub fn a_plan_waits_for_slow_tests_test() -> Nil {
  use slow <- tools_support.hub(says("running"))
  let lines = slow_plan(slow)
  let #(session, turn, _) = decided(slow, lines, "approve")
  assert allow(slow, turn, lines) == ready
  assert string.contains(step(slow, turn, lines, 1), "\"answer\"")
  assert step_waits(slow, turn, lines, 2)
  // The engine may ask again too early, and the server hears nothing.
  assert step_waits(slow, turn, lines, 2)
  assert tools_support.sends(slow) == 2
  let assert #(200, _) = send_support.wait(slow.context, turn)
  let #(_, shown) = support.read(slow.context, session)
  assert string.contains(shown, "\"state\":\"waiting\"")
  assert string.contains(shown, "\"looks_again_at\":\"")
  assert send_support.cards(slow.context, session) == []

  hurry(slow, turn, ["look_at"])
  let quiet = tools_support.answering(slow, Breaks)
  let turn = send_support.resume(quiet.context, session)
  assert allow(quiet, turn, lines) == ready
  assert string.contains(step(quiet, turn, lines, 1), "\"answer\"")
  assert step_waits(quiet, turn, lines, 2)
  let assert #(200, _) = send_support.wait(quiet.context, turn)

  hurry(slow, turn, ["look_at"])
  let good = tools_support.answering(slow, says("good"))
  let turn = send_support.resume(good.context, session)
  assert allow(good, turn, lines) == ready
  assert string.contains(step(good, turn, lines, 2), "good")
  assert string.contains(step(good, turn, lines, 3), "\"answer\"")
  assert tools_support.sends(slow) == 3
}

pub fn a_wait_that_is_over_stops_the_plan_test() -> Nil {
  use hub <- tools_support.hub(says("running"))
  let lines = slow_plan(hub)
  let #(_, turn, _) = decided(hub, lines, "approve")
  assert allow(hub, turn, lines) == ready
  let _ = step(hub, turn, lines, 1)
  assert step_waits(hub, turn, lines, 2)
  hurry(hub, turn, ["look_at", "give_up_at"])
  assert string.contains(
    step(hub, turn, lines, 2),
    "/status was still \\\"running\\\" after 5 minutes",
  )
  assert step(hub, turn, lines, 3) == too_early
}

/// A tool that says no will say it again.
pub fn an_error_of_a_tool_ends_the_wait_test() -> Nil {
  use whole <- tools_support.hub(says("running"))
  let lines = slow_plan(whole)
  let #(_, turn, _) = decided(whole, lines, "approve")
  assert allow(whole, turn, lines) == ready
  let _ = step(whole, turn, lines, 1)
  let no =
    "\"result\":{\"isError\":true,\"content\":[{\"type\":\"text\",\"text\":\"no\"}]}"
  let hub = tools_support.answering(whole, Says(no))
  assert string.contains(step(hub, turn, lines, 2), "\"error\"")
  assert step(hub, turn, lines, 3) == too_early
}
