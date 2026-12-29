//// A list of calls: one question for those that need a yes, and then each of
//// them is a call like any other.

import gleam/erlang/process
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/approval_api
import hub/context.{type Context}
import hub/mcp/tools_support.{type Hub, Breaks, Works}
import hub/send_support
import hub/support.{type Turn}
import hub/turn_progress_test as journal
import sessions
import turn_progress

/// What a program reads.
const worked = "{\"answer\":\"worked\"}"

const ready = #(200, "{\"state\":\"ready\",\"content\":\"\"}")

/// A line of the file. `tool` is `find`, which asks nobody, or `drop`.
fn line(hub: Hub, tool: String, id: Int) -> String {
  "{\"tool\":\""
  <> hub.server
  <> "/"
  <> tool
  <> "\",\"arguments\":{\"id\":"
  <> int.to_string(id)
  <> "}}"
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
fn row(hub: Hub, turn: Turn, number: Int, text: String) -> #(Int, String) {
  let id = "c1/" <> int.to_string(number)
  send(hub.context, turn, id, "call_tool", text)
}

/// The person answers the one question about this list.
fn decided(
  hub: Hub,
  lines: List(String),
  decision: String,
) -> #(String, Turn, String) {
  decided_while(hub, lines, decision, fn() { Nil })
}

/// `meanwhile` happens while the turn waits for the person.
fn decided_while(
  hub: Hub,
  lines: List(String),
  decision: String,
  meanwhile: fn() -> Nil,
) -> #(String, Turn, String) {
  let #(session, turn) = send_support.claimed(hub.context)
  assert allow(hub, turn, lines) == send_support.waiting
  let assert #(200, _) = send_support.wait(hub.context, turn)
  let assert [card] = send_support.cards(hub.context, session)
  meanwhile()
  let assert #(200, _) =
    send_support.answer(hub.context, session, turn.id, card, decision)
  #(session, send_support.resume(hub.context, session), card.arguments)
}

const file = "{\"calls\":\"calls\",\"answers\":\"out\",\"in_order\":false}"

pub fn aggregate_text_cannot_hide_an_unconfirmed_member_test() -> Nil {
  use hub <- tools_support.hub(Breaks)
  let #(session, turn) = send_support.claimed(hub.context)
  journal.write(
    hub.context,
    turn,
    "dispatch",
    journal.start("call_tools", file),
  )
  let text = line(hub, "find", 1)
  assert allow(hub, turn, [text]) == ready
  let assert #(200, answer) = row(hub, turn, 1, text)
  assert support.text_of(answer, "state") == "unknown"
  let report =
    "1 calls, 0 of them with an error, 1 with an unknown outcome. The answers are in out, which begins:\n"
  journal.write(hub.context, turn, "report", [
    journal.result_event("c1", report),
  ])
  journal.inspect(hub.context, turn, 1)
  journal.inspect(hub.context, turn, 1)
  assert support.states(hub.context, session) == [sessions.Waiting]
  let assert Ok(Some(turn_progress.Warning(_, reason))) =
    turn_progress.warning(hub.database, turn.id)
  assert reason == "outcome_unknown"
  assert tools_support.sends(hub) == 1
  assert sessions.stop_turn(hub.context.turns, session, turn.id)
    == Ok(sessions.StoppedNow)
}

pub fn a_fast_member_cannot_end_its_siblings_window_test() -> Nil {
  let entered = process.new_subject()
  let pause = fn(_) {
    let resume = process.new_subject()
    process.send(entered, resume)
    let assert Ok(Nil) = process.receive(resume, 10_000)
    Nil
  }
  use hub <- tools_support.hub_that(Works, pause)
  let fast = tools_support.answering(hub, Works)
  let #(_, turn) = send_support.claimed(hub.context)
  journal.write(
    hub.context,
    turn,
    "dispatch",
    journal.start("call_tools", file),
  )
  let middle = [3, 4, 5, 6, 7, 8]
  let lines =
    list.map([1, 2, ..list.append(middle, [9, 10])], line(hub, "find", _))
  assert allow(hub, turn, lines) == ready
  let done = process.new_subject()
  let run = fn(hub, n) { row(hub, turn, n, line(hub, "find", n)) }
  let pair = fn(n) {
    process.spawn(fn() { process.send(done, run(hub, n + 1)) })
    let assert Ok(resume) = process.receive(entered, 5000)
    assert send_support.content(run(fast, n)) == worked
    journal.inspect(hub.context, turn, 1)
    journal.inspect(hub.context, turn, 1)
    let warning = turn_progress.warning(hub.database, turn.id)
    process.send(resume, Nil)
    let assert Ok(reply) = process.receive(done, 5000)
    assert send_support.content(reply) == worked
    assert warning == Ok(None)
  }
  pair(1)
  list.each(middle, fn(n) {
    assert send_support.content(run(fast, n)) == worked
  })
  pair(9)
  assert tools_support.sends(hub) == 10
}

pub fn a_return_does_not_erase_an_outstanding_command_deadline_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let #(_, turn) = send_support.claimed(hub.context)
  let call = line(hub, "find", 1)
  journal.write(
    hub.context,
    turn,
    "dispatch",
    journal.starting([
      #("c1", "call_tool", call),
      #("cmd", "bash", "{\"command\":\"sleep 2\",\"timeout\":10}"),
    ]),
  )
  assert send_support.content(send(hub.context, turn, "c1", "call_tool", call))
    == worked
  journal.inspect(hub.context, turn, 1)
  assert turn_progress.warning(hub.database, turn.id) == Ok(None)
  journal.write(hub.context, turn, "results", [
    journal.result_event("cmd", "ok"),
    journal.result_event("c1", worked),
  ])
  journal.inspect(hub.context, turn, 1)
  let assert Ok(Some(turn_progress.Warning("tool_result", _))) =
    turn_progress.warning(hub.database, turn.id)
  Nil
}

pub fn one_yes_lets_every_call_of_the_list_go_once_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let lines = [line(hub, "find", 1), line(hub, "drop", 2), line(hub, "drop", 3)]
  let #(session, turn, shown) = decided(hub, lines, "approve")
  // The person sees what needs them, with the place in the list.
  assert string.replace(shown, hub.server, "crm")
    == "2 calls. The file has 1 more that no person has to allow.
2. crm/drop
   id: 2
3. crm/drop
   id: 3"
  assert tools_support.sends(hub) == 0
  assert allow(hub, turn, lines) == ready
  let made =
    list.index_map(lines, fn(text, index) { row(hub, turn, index + 1, text) })
  assert list.map(made, send_support.content) == list.repeat(worked, 3)
  assert tools_support.sends(hub) == 3
  // An engine that starts again finds what was done.
  assert allow(hub, turn, lines) == ready
  let again =
    list.index_map(lines, fn(text, index) { row(hub, turn, index + 1, text) })
  assert again == made
  assert tools_support.sends(hub) == 0
  assert send_support.cards(hub.context, session) == []
}

pub fn a_yes_for_a_list_is_for_its_calls_alone_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let lines = [line(hub, "drop", 1)]
  let #(_, turn, _) = decided(hub, lines, "approve")
  // Before the engine asks for the list again no call has a yes.
  assert row(hub, turn, 2, line(hub, "drop", 1)) == send_support.waiting
  let #(_, turn, _) = decided(hub, lines, "approve")
  assert allow(hub, turn, lines) == ready
  assert string.contains(
    send_support.content(row(hub, turn, 1, line(hub, "drop", 2))),
    "other arguments",
  )
  assert row(hub, turn, 2, line(hub, "drop", 1)) == send_support.waiting
  assert string.contains(
    send_support.content(allow(hub, turn, [line(hub, "drop", 2)])),
    "some of its calls may have been made",
  )
  assert tools_support.sends(hub) == 0
}

pub fn a_list_cannot_give_its_yes_to_a_replacement_server_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let drop = line(hub, "drop", 1)
  let #(_, turn, _) = decided(hub, [drop], "approve")
  tools_support.move(hub)
  assert string.contains(
    send_support.content(allow(hub, turn, [drop])),
    "not sent",
  )
  tools_support.publish(hub, tools_support.text("ask"))
  assert allow(hub, turn, [drop]) != ready
  assert row(hub, turn, 1, drop) == send_support.waiting
  assert tools_support.sends(hub) == 0
}

pub fn a_no_sends_nothing_of_the_list_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let lines = [line(hub, "find", 1), line(hub, "drop", 2)]
  let #(_, turn, _) = decided(hub, lines, "deny")
  assert string.contains(
    send_support.content(allow(hub, turn, lines)),
    "the person denied",
  )
  assert tools_support.sends(hub) == 0
}

/// Whoever was asked decides, also when the tools ask nobody any more.
pub fn a_no_counts_when_the_tools_stop_asking_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let lines = [line(hub, "drop", 1), line(hub, "drop", 2)]
  let #(_, turn, _) =
    decided_while(hub, lines, "deny", fn() {
      tools_support.publish(hub, tools_support.text("allow"))
    })
  assert string.contains(
    send_support.content(allow(hub, turn, lines)),
    "the person denied",
  )
}

/// A tool that begins to ask holds its own call, and the list goes on behind it.
pub fn a_list_goes_on_after_the_catalog_changed_test() -> Nil {
  use hub <- tools_support.hub(Works)
  tools_support.publish(hub, tools_support.text("allow"))
  let #(session, turn) = send_support.claimed(hub.context)
  let lines = [line(hub, "drop", 1), line(hub, "drop", 2)]
  assert allow(hub, turn, lines) == ready
  assert send_support.content(row(hub, turn, 1, line(hub, "drop", 1))) == worked
  tools_support.publish(hub, tools_support.text("ask"))
  assert row(hub, turn, 2, line(hub, "drop", 2)) == send_support.waiting
  let assert #(200, _) = send_support.wait(hub.context, turn)
  let assert [card] = send_support.cards(hub.context, session)
  let assert #(200, _) =
    send_support.answer(hub.context, session, turn.id, card, "approve")
  let turn = send_support.resume(hub.context, session)
  assert allow(hub, turn, lines) == ready
  let made =
    list.index_map(lines, fn(text, index) { row(hub, turn, index + 1, text) })
  assert list.map(made, send_support.content) == [worked, worked]
  assert tools_support.sends(hub) == 2
}

/// The person is told of a call of the first list that nobody knows about.
pub fn a_second_list_tells_of_an_unknown_call_test() -> Nil {
  use hub <- tools_support.hub(Breaks)
  let lines = [line(hub, "drop", 1)]
  let #(session, turn, _) = decided(hub, lines, "approve")
  assert allow(hub, turn, lines) == ready
  assert string.contains(
    row(hub, turn, 1, line(hub, "drop", 1)).1,
    "\"state\":\"unknown\"",
  )
  assert send(hub.context, turn, "c2", "call_tools", line(hub, "drop", 1))
    == send_support.waiting
  let assert #(200, _) = send_support.wait(hub.context, turn)
  let assert [card] = send_support.cards(hub.context, session)
  assert card.earlier_calls == approval_api.OutcomeUnknown
}

pub fn a_list_that_needs_nobody_is_ready_at_once_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let #(_, turn) = send_support.claimed(hub.context)
  assert allow(hub, turn, [line(hub, "find", 1), "", line(hub, "find", 2)])
    == ready
}

/// What cannot be taken back is not hidden in a list of other calls.
pub fn a_tool_that_asks_alone_shares_no_list_test() -> Nil {
  use hub <- tools_support.hub(Works)
  tools_support.publish(hub, tools_support.text("ask_alone"))
  let #(_, turn) = send_support.claimed(hub.context)
  let mixed = [line(hub, "drop", 1), line(hub, "find", 2)]
  assert string.contains(
    send_support.content(allow(hub, turn, mixed)),
    "/drop cannot be taken back",
  )
  let lines = [line(hub, "drop", 1), line(hub, "drop", 2)]
  let #(_, turn, _) = decided(hub, lines, "approve")
  assert allow(hub, turn, lines) == ready
  let made =
    list.index_map(lines, fn(text, index) { row(hub, turn, index + 1, text) })
  assert list.map(made, send_support.content) == [worked, worked]
  assert tools_support.sends(hub) == 2
}

pub fn a_list_that_cannot_be_made_asks_nobody_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let #(session, turn) = send_support.claimed(hub.context)
  let drop = line(hub, "drop", 1)
  use #(lines, wanted) <- list.each([
    #([drop, "{}"], "line 2 must be {"),
    #([""], "the file has no calls"),
    #([drop, line(hub, "nothing", 1)], "/nothing: there is no such tool"),
    #(list.repeat(drop, 1001), "up to 1000 calls"),
    #(
      [string.replace(drop, ":1}", ":\"\u{202E}x\"}")],
      "call 1 holds invisible",
    ),
  ])
  assert string.contains(send_support.content(allow(hub, turn, lines)), wanted)
  assert send_support.cards(hub.context, session) == []
}

pub fn a_stopped_turn_makes_nothing_of_an_allowed_list_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let lines = [line(hub, "drop", 1), line(hub, "drop", 2)]
  let #(session_id, turn, _) = decided(hub, lines, "approve")
  assert allow(hub, turn, lines) == ready
  let assert Ok(_) =
    sessions.stop_turn(hub.context.turns, session_id:, turn_id: turn.id)
  let assert #(409, _) = row(hub, turn, 1, line(hub, "drop", 1))
  assert tools_support.sends(hub) == 0
}

pub fn equal_lists_at_once_use_one_yes_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let lines = [line(hub, "drop", 1)]
  let #(_, turn, _) = decided(hub, lines, "approve")
  let answers = process.new_subject()
  let asks = list.repeat(Nil, 10)
  list.each(asks, fn(_) {
    use <- process.spawn
    process.send(answers, allow(hub, turn, lines))
  })
  let seen =
    list.map(asks, fn(_) {
      let assert Ok(answer) = process.receive(answers, 20_000)
      answer
    })
  assert list.all(seen, fn(answer) { answer == ready })
  assert send_support.content(row(hub, turn, 1, line(hub, "drop", 1))) == worked
  assert tools_support.sends(hub) == 1
}
