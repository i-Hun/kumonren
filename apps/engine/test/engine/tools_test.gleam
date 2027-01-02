//// The tools of a turn: what a call asks of the hub and what the model reads.

import agent_loop
import engine/fake_hub
import engine/hub_client.{type Call}
import engine/model_profile
import engine/tools
import gleam/erlang/process
import gleam/list
import gleam/option.{None}
import gleam/string

const claimed =
  hub_client.Turn(
    check: None,
    script: None,
    own_instructions: "",
    delegation: None,
    worktree: None,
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

/// The report of the call, and what the hub was asked for it.
fn run(
  name: String,
  arguments: String,
  reply: fake_hub.Reply,
) -> #(agent_loop.ToolReport, List(Call)) {
  let calls = process.new_subject()
  let send = fn(call) {
    process.send(calls, call)
    reply
  }
  let task = agent_loop.task(report_a: "a", report_b: "b")
  let call = agent_loop.tool_call(id: "c 1", name:, arguments:)
  let report = tools.run(send, claimed, task, call)
  #(report, received(calls))
}

fn received(calls: process.Subject(Call)) -> List(Call) {
  case process.receive(calls, within: 0) {
    Ok(call) -> [call, ..received(calls)]
    Error(Nil) -> []
  }
}

pub fn a_result_is_read_from_the_asked_byte_test() -> Nil {
  let #(report, asked) =
    run(
      "read_result",
      "{\"result\":3,\"offset\":10}",
      Ok(#(200, "{\"content\":\"part\",\"next\":14,\"total_bytes\":90}")),
    )
  assert report
    == agent_loop.returned("c 1", "part\n[from byte 10 of 90; next offset 14]")
  let assert [call] = asked
  assert call.path == "/internal/v1/turns/t1/read-result"
  assert call.token == "turn-token"
  assert call.body == "{\"result\":3,\"offset\":10}"

  let #(report, asked) =
    run(
      "read_result",
      "{\"result\":3}",
      Ok(#(200, "{\"content\":\"all\",\"next\":null,\"total_bytes\":3}")),
    )
  assert report
    == agent_loop.returned("c 1", "all\n[from byte 0 of 3; the end]")
  let assert [call] = asked
  assert call.body == "{\"result\":3,\"offset\":0}"
}

pub fn an_edit_has_one_key_for_one_call_test() -> Nil {
  let edited = Ok(#(200, "{\"state\":\"edited\"}"))
  let #(report, asked) =
    run(
      "edit_result",
      "{\"result\":3,\"action\":\"retell\",\"text\":\"short\"}",
      edited,
    )
  assert report == agent_loop.returned("c 1", "done")
  let assert [first] = asked
  assert first.path == "/internal/v1/turns/t1/edit-result"
  assert first.body == "{\"result\":3,\"action\":\"retell\",\"text\":\"short\"}"
  // The id of the model has a space, which no key may have.
  assert string.starts_with(first.key, "edit-")
  assert !string.contains(first.key, " ")
  let #(_, asked) =
    run("edit_result", "{\"result\":4,\"action\":\"remove\"}", edited)
  let assert [second] = asked
  assert second.key == first.key
  assert second.body == "{\"result\":4,\"action\":\"remove\"}"
}

pub fn the_results_are_listed_with_their_numbers_test() -> Nil {
  let body =
    "{\"results\":[{\"result\":3,\"tool\":\"atlas.read\",\"arguments\":\"{}\",\"bytes\":9,\"in_summary\":true},{\"result\":5,\"tool\":\"read_result\",\"arguments\":\"{}\",\"bytes\":7,\"in_summary\":false}]}"
  let #(report, _) = run("list_results", "{}", Ok(#(200, body)))
  assert report
    == agent_loop.returned(
      "c 1",
      "3: atlas.read {}, 9 bytes, in the summary\n5: read_result {}, 7 bytes",
    )
}

pub fn a_result_of_an_earlier_turn_is_not_said_to_be_in_the_summary_test() -> Nil {
  let body =
    "{\"results\":[{\"result\":1000003,\"tool\":\"call_tool\",\"arguments\":\"{}\",\"bytes\":9,\"in_summary\":false}]}"
  let #(report, _) = run("list_results", "{}", Ok(#(200, body)))
  assert report
    == agent_loop.returned(
      "c 1",
      "1000003: call_tool {}, 9 bytes, earlier turn",
    )
}

/// The model reads the refusal and may try something else.
pub fn a_refusal_is_a_result_test() -> Nil {
  let refused = Ok(#(404, "{\"error\":\"unknown_result\"}"))
  let #(report, _) = run("read_result", "{\"result\":99}", refused)
  assert report == agent_loop.errored("c 1", "error: unknown_result")
  let #(report, _) = run("atlas.read", "{\"report\":\"a\"}", refused)
  assert report == agent_loop.errored("c 1", "error: unknown_result")
}

pub fn a_broken_call_asks_the_hub_nothing_test() -> Nil {
  use #(name, arguments) <- list.each([
    #("read_result", "{\"result\":\"three\"}"),
    #("edit_result", "{\"result\":3}"),
    #("atlas.read", "{\"report\":\"secret\"}"),
  ])
  let #(_, asked) = run(name, arguments, Ok(#(200, "{}")))
  assert asked == []
}
