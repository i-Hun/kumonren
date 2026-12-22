//// The turn loop through the public file only, as another package sees it.

import agent_loop
import gleam/erlang/process
import gleam/json
import gleam/list

pub fn a_turn_runs_a_call_and_finishes_test() {
  let call = agent_loop.tool_call(id: "r1", name: "read", arguments: "{}")
  let recorded = process.new_subject()
  let ports =
    agent_loop.turn_ports(
      complete: fn(request) {
        case request.number {
          1 -> Ok(agent_loop.completion("", [call], agent_loop.tool_use()))
          _ -> Ok(agent_loop.completion("done", [], agent_loop.stopped()))
        }
      },
      record: fn(position, entries) {
        process.send(recorded, #(position, list.length(entries)))
        Ok(Nil)
      },
      execute: agent_loop.execute_in_processes(
        fn(call) { agent_loop.returned(call.id, "content") },
        fn() { False },
        10,
      ),
      control: fn() { agent_loop.continue_turn() },
      steering: fn() { [] },
      follow_up: fn() { [] },
    )
  let config =
    agent_loop.turn_config(
      tools: [
        agent_loop.shared_tool("read", "Read a file.", json.object([])),
        agent_loop.exclusive_tool("write", "Write a file.", json.object([])),
      ],
      request_limit: 3,
      context_window: 10_000,
      max_output_tokens: 100,
    )
  let go = agent_loop.said(agent_loop.user_message("go"))
  let result = agent_loop.run_turn(ports, config, [go])
  assert result.end == agent_loop.TurnFinished("done")
  // The reply after the first message, the mark, the result, the last reply.
  list.each([#(1, 1), #(2, 1), #(3, 1), #(4, 1)], fn(expected) {
    assert process.receive(recorded, within: 0) == Ok(expected)
  })
  assert read_journal(result.entries)
    == [
      "user go",
      "assistant ",
      "started r1",
      "result content",
      "assistant done",
    ]
}

fn read_journal(entries: List(agent_loop.TurnEntry)) -> List(String) {
  case entries {
    [] -> []
    [entry, ..rest] -> [
      agent_loop.read_entry(
        entry,
        said: fn(message) {
          agent_loop.read_message(
            message,
            system: fn(text) { "system " <> text },
            user: fn(text) { "user " <> text },
            assistant: fn(text, _) { "assistant " <> text },
            tool_result: fn(_, content) { "result " <> content },
          )
        },
        dispatched: fn(id) { "started " <> id },
        held: fn(id) { "held " <> id },
      ),
      ..read_journal(rest)
    ]
  }
}
