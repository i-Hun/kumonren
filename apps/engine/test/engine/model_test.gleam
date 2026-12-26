//// The model sees the working copy of the hub, never the messages of the loop.

import agent_loop
import engine/fake_hub
import engine/hub_client.{type Call}
import engine/journal
import engine/model
import engine/model_profile
import engine/turn
import gleam/erlang/process
import gleam/list
import gleam/option.{None}
import gleam/string

const claimed =
  hub_client.Turn(
    check: None,
    script: None,
    own_instructions: "",
    vision: hub_client.TextOnly,
    agent: None,
    profile: model_profile.Guided,
    id: "t1",
    token: "turn-token",
    model: "m",
    reports: ["a", "b"],
    claim_seconds: 900,
    question: "Compare",
    tools: [],
    sandbox: None,
  )

const a_call =
  "{\\\"id\\\":\\\"c\\\",\\\"name\\\":\\\"read\\\",\\\"arguments\\\":\\\"{}\\\"}"

const ready =
  "{\"state\":\"ready\",\"messages\":[{\"kind\":\"user\",\"text\":\"the copy\"}]}"

const summarize =
  "{\"state\":\"summarize\",\"through\":4,\"source\":[{\"kind\":\"assistant\",\"text\":\"\",\"tool_calls\":[{\"id\":\"c\",\"name\":\"atlas.read\",\"arguments\":\"{}\"}]},{\"kind\":\"tool_result\",\"call_id\":\"c\",\"content\":\"old\"}],\"summary_tokens\":30,\"summary_bytes\":10}"

fn answer(text: String) -> fake_hub.Reply {
  Ok(#(
    200,
    "{\"output\":\"{\\\"content\\\":\\\""
      <> text
      <> "\\\",\\\"tool_calls\\\":[]}\"}",
  ))
}

/// Replies in order and gives back every call.
fn script(
  replies: List(fake_hub.Reply),
) -> #(hub_client.Send, fn() -> List(Call)) {
  let left = process.new_subject()
  list.each(replies, process.send(left, _))
  let calls = process.new_subject()
  let send = fn(call) {
    process.send(calls, call)
    let assert Ok(reply) = process.receive(left, within: 0)
    reply
  }
  #(send, fn() { received(calls) })
}

fn received(calls: process.Subject(Call)) -> List(Call) {
  case process.receive(calls, within: 0) {
    Ok(call) -> [call, ..received(calls)]
    Error(Nil) -> []
  }
}

/// One request of a loop that holds its own messages.
fn ask(send: hub_client.Send) -> agent_loop.TurnEnd {
  run(send).end
}

fn run(send: hub_client.Send) -> agent_loop.TurnResult {
  run_with(model.complete(send, claimed, _, 0, fn() { False }))
}

fn run_with(
  complete: fn(agent_loop.ModelRequest) ->
    Result(agent_loop.Completion, agent_loop.PortError),
) -> agent_loop.TurnResult {
  let ports =
    agent_loop.turn_ports(
      complete:,
      record: fn(_, _, _) { Ok(Nil) },
      execute: fn(_) { [] },
      control: agent_loop.continue_turn,
      steering: fn() { Ok([]) },
      steer_policy: agent_loop.skip_batches,
    )
  let config =
    agent_loop.turn_config(
      tools: [],
      request_limit: 1,
      context_window: 0,
      max_output_tokens: 0,
    )
  let entries = [agent_loop.said(agent_loop.user_message("of the loop"))]
  agent_loop.run_turn(ports, config, entries)
}

fn keys(calls: List(Call)) -> List(String) {
  list.map(calls, fn(call) { call.key })
}

pub fn the_working_copy_is_sent_test() -> Nil {
  let #(send, calls) = script([Ok(#(200, ready)), answer("done")])
  assert ask(send) == agent_loop.TurnFinished("done")
  let assert [context, asked] = calls()
  // The tools are no part of the copy, so the hub hears their size.
  assert context.body == "{\"tools_bytes\":2}"
  assert asked.key == "model-1"
  assert string.contains(asked.body, "the copy")
  assert !string.contains(asked.body, "of the loop")
}

/// One entry of the journal as the hub gives it back.
fn entry(reasoning: String) -> String {
  "{\"kind\":\"assistant\",\"text\":\"said\","
  <> reasoning
  <> "\"tool_calls\":[{\"id\":\"c\",\"name\":\"read\",\"arguments\":\"{}\"}]}"
}

fn read(entry: String) -> List(agent_loop.TurnEntry) {
  let #(send, _) = script([Ok(#(200, "{\"entries\":[" <> entry <> "]}"))])
  let assert Ok(entries) = journal.read(send, claimed)
  entries
}

pub fn the_journal_keeps_the_reasoning_test() -> Nil {
  let entries = read(entry("\"reasoning\":\"I must read\","))
  let #(send, calls) = script([Ok(#(200, "{}"))])
  let replay = journal.Completion(1, 128, agent_loop.length_limit)
  assert journal.record(send, claimed, 0, entries, replay, []) == Ok(Nil)
  let assert [stored] = calls()
  assert stored.body
    == "{\"events\":["
    <> entry("\"reasoning\":\"I must read\",")
    <> "],\"replay\":{\"kind\":\"completion\",\"number\":1,\"max_output_tokens\":128,\"finish\":\"length\"}}"
}

pub fn aborted_and_held_calls_keep_distinct_outcomes_test() -> Nil {
  let entries = [
    agent_loop.said(agent_loop.tool_result_message("a", "aborted", None)),
    agent_loop.held("b"),
  ]
  let replay =
    journal.Reports([agent_loop.aborted("a"), agent_loop.needs_human("b")])
  let #(send, calls) = script([Ok(#(200, "{}"))])
  assert journal.record(send, claimed, 5, entries, replay, []) == Ok(Nil)
  let assert [stored] = calls()
  assert string.ends_with(
    stored.body,
    "\"replay\":{\"kind\":\"reports\",\"reports\":[{\"call_id\":\"a\",\"outcome\":\"aborted\"},{\"call_id\":\"b\",\"outcome\":\"held\"}]}}",
  )
}

pub fn an_entry_without_reasoning_is_still_read_test() -> Nil {
  assert read(entry("")) == read(entry("\"reasoning\":\"\","))
}

/// The answer to the person is the text alone; the journal gets the reasoning.
pub fn the_reasoning_of_an_answer_goes_to_the_loop_only_test() -> Nil {
  let output =
    "{\"output\":\"{\\\"content\\\":\\\"done\\\",\\\"reasoning\\\":\\\"I thought\\\",\\\"tool_calls\\\":[]}\"}"
  let #(send, _) = script([Ok(#(200, ready)), Ok(#(200, output))])
  let result = run(send)
  assert result.end == agent_loop.TurnFinished("done")
  let assert Ok(last) = list.last(result.entries)
  assert last
    == agent_loop.said(agent_loop.assistant_message("done", "I thought", []))
}

pub fn a_cut_answer_ends_at_the_output_limit_test() -> Nil {
  use #(cut, calls, finish) <- list.each([
    #(",\\\"cut\\\":true", "", agent_loop.length_limit),
    #(",\\\"cut\\\":true", a_call, agent_loop.length_limit),
    #(",\\\"cut\\\":false", "", agent_loop.stopped),
    #(",\\\"cut\\\":false", a_call, agent_loop.tool_use),
    // Saved before the field was there.
    #("", "", agent_loop.stopped),
  ])
  let output =
    "{\"output\":\"{\\\"content\\\":\\\"half\\\",\\\"tool_calls\\\":["
    <> calls
    <> "]"
    <> cut
    <> "}\"}"
  let #(send, _) = script([Ok(#(200, ready)), Ok(#(200, output))])
  let finishes = process.new_subject()
  let _ =
    run_with(fn(request) {
      let assert Ok(completion) =
        model.complete(send, claimed, request, 0, fn() { False })
      process.send(finishes, completion.finish)
      Error(agent_loop.unavailable())
    })
  assert process.receive(finishes, within: 0) == Ok(finish)
}

pub fn a_long_copy_is_summarised_through_the_paid_route_test() -> Nil {
  let #(send, calls) =
    script([
      Ok(#(200, summarize)),
      answer("a summary of old"),
      Ok(#(200, "{\"state\":\"recorded\"}")),
      Ok(#(200, ready)),
      answer("done"),
    ])
  assert ask(send) == agent_loop.TurnFinished("done")
  let calls = calls()
  assert keys(calls)
    == ["context", "summary-4", "summary-4", "context", "model-1"]
  let assert [_, asked, stored, ..] = calls
  assert string.ends_with(asked.path, "/model-calls")
  assert string.contains(asked.body, "old")
  assert string.contains(asked.body, "at most 30 tokens")
  assert string.ends_with(stored.path, "/events")
  // Ten bytes of it fit the copy.
  assert stored.body
    == "{\"events\":[{\"kind\":\"summary\",\"through\":4,\"text\":\"a summary \"}]}"
}

pub fn the_hub_builds_the_paid_session_summary_request_test() -> Nil {
  let plan = string.replace(summarize, "\"through\":4", "\"through\":-1")
  let #(send, calls) =
    script([
      Ok(#(200, plan)),
      Ok(#(200, "{\"summary\":\"short\"}")),
      Ok(#(200, "{\"state\":\"recorded\"}")),
      Ok(#(200, ready)),
      answer("done"),
    ])
  assert ask(send) == agent_loop.TurnFinished("done")
  let assert [_, paid, receipt, _, _] = calls()
  assert paid.key == "summary--1-2"
  assert string.ends_with(paid.path, "/model-calls")
  assert paid.body == "{\"model\":\"m\",\"tools_bytes\":2}"
  assert receipt.key == paid.key
  assert receipt.body
    == "{\"events\":[{\"kind\":\"summary\",\"through\":-1,\"text\":\"short\"}]}"
}

/// A person reads the answer, never a summary that the model makes for itself.
pub fn only_the_text_of_an_answer_is_shown_test() -> Nil {
  let #(send, calls) =
    script([
      Ok(#(200, summarize)),
      answer("a summary of old"),
      Ok(#(200, "{\"state\":\"recorded\"}")),
      Ok(#(200, ready)),
      answer("done"),
    ])
  assert ask(send) == agent_loop.TurnFinished("done")
  let shown =
    calls()
    |> list.filter(fn(call) { string.ends_with(call.path, "/model-calls") })
    |> list.map(fn(call) {
      #(call.key, string.contains(call.body, "\"show_text\":true"))
    })
  assert shown == [#("summary-4", False), #("model-1", True)]
}

pub fn a_summary_without_money_ends_the_turn_test() -> Nil {
  let #(send, calls) =
    script([
      Ok(#(200, summarize)),
      Ok(#(409, "{\"error\":\"turn_limit_reached\"}")),
    ])
  assert ask(send) == agent_loop.TurnBudgetExhausted("turn_limit_reached")
  assert keys(calls()) == ["context", "summary-4"]
}

pub fn a_context_over_the_limit_fails_the_turn_and_sends_nothing_test() -> Nil {
  let calls = process.new_subject()
  let send = fn(call: Call) {
    process.send(calls, call)
    case fake_hub.action(call) {
      "history" -> Ok(#(200, "{\"entries\":[]}"))
      "steering" -> Ok(#(200, "{\"messages\":[]}"))
      "context" -> Ok(#(409, "{\"error\":\"context_too_large\"}"))
      _ -> Ok(#(200, "{}"))
    }
  }
  assert fake_hub.run(send, claimed) == turn.Failed("context_too_large")
  let calls = received(calls)
  assert keys(calls) == ["history", "journal-0", "steering", "context", "fail"]
}
