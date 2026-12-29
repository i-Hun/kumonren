//// The turn loop through the public file only, as another package sees it.

import agent_loop
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/string

pub fn a_turn_runs_a_call_and_finishes_test() -> Nil {
  let call = agent_loop.tool_call(id: "r1", name: "read", arguments: "{}")
  let recorded = process.new_subject()
  let ports =
    agent_loop.turn_ports(
      complete: fn(request) {
        case request.number {
          1 -> Ok(agent_loop.completion("", "", [call], agent_loop.tool_use))
          _ -> Ok(agent_loop.completion("done", "", [], agent_loop.stopped))
        }
      },
      record: fn(position, entries, _) {
        process.send(recorded, #(position, list.length(entries)))
        Ok(Nil)
      },
      execute: agent_loop.execute_in_processes(
        fn(call) { agent_loop.returned(call.id, "content") },
        fn() { False },
        10,
      ),
      control: fn() { agent_loop.continue_turn() },
      steering: fn() { Ok([]) },
      steer_policy: agent_loop.skip_batches,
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

pub fn steering_during_a_model_reply_skips_even_the_first_call_test() -> Nil {
  let call = agent_loop.tool_call(id: "w", name: "write", arguments: "{}")
  let corrections = [#(3, "keep"), #(7, "both files")]
  let inbox = process.new_subject()
  let recorded = process.new_subject()
  let ports =
    agent_loop.turn_ports(
      complete: fn(request) {
        case request.number {
          1 -> {
            process.send(inbox, corrections)
            Ok(agent_loop.completion("", "", [call], agent_loop.tool_use))
          }
          _ -> {
            assert list.drop(request.messages, 3)
              == [
                agent_loop.user_message("keep"),
                agent_loop.user_message("both files"),
              ]
            Ok(agent_loop.completion("done", "", [], agent_loop.stopped))
          }
        }
      },
      record: fn(position, entries, messages) {
        process.send(recorded, #(position, entries, messages))
        Ok(Nil)
      },
      execute: fn(_) { panic as "the write must not start" },
      control: agent_loop.continue_turn,
      steering: fn() {
        case process.receive(inbox, 0) {
          Ok(messages) -> Ok(messages)
          Error(_) -> Ok([])
        }
      },
      steer_policy: agent_loop.skip_batches,
    )
  let config =
    agent_loop.turn_config(
      tools: [agent_loop.exclusive_tool("write", "Write.", json.object([]))],
      request_limit: 2,
      context_window: 10_000,
      max_output_tokens: 100,
    )
  let go = agent_loop.said(agent_loop.user_message("go"))
  let result = agent_loop.run_turn(ports, config, [go])
  assert result.end == agent_loop.TurnFinished("done")
  let assert Ok(#(1, [_], [])) = process.receive(recorded, 0)
  let assert Ok(#(2, [skipped], messages)) = process.receive(recorded, 0)
  assert messages == corrections
  let assert [_, _, third, _, _, last] = result.entries
  assert third == skipped
  assert process.receive(recorded, 0) == Ok(#(5, [last], []))
}

/// The requests of a turn whose first reply has a call and this reasoning.
fn requests(reasoning: String) -> List(#(String, Int)) {
  let call = agent_loop.tool_call(id: "r1", name: "read", arguments: "{}")
  let asked = process.new_subject()
  let ports =
    agent_loop.turn_ports(
      complete: fn(request) {
        let messages = agent_loop.messages_json(request.messages)
        process.send(asked, #(messages, request.max_output_tokens))
        case request.number {
          1 -> agent_loop.completion("", reasoning, [call], agent_loop.tool_use)
          _ -> agent_loop.completion("done", "", [], agent_loop.stopped)
        }
        |> Ok
      },
      record: fn(_, _, _) { Ok(Nil) },
      execute: list.map(_, fn(call: agent_loop.ToolCall) {
        agent_loop.returned(call.id, "content")
      }),
      control: agent_loop.continue_turn,
      steering: fn() { Ok([]) },
      steer_policy: agent_loop.skip_batches,
    )
  let config =
    agent_loop.turn_config(
      tools: [agent_loop.shared_tool("read", "Read.", json.object([]))],
      request_limit: 2,
      context_window: 10_000,
      max_output_tokens: 10_000,
    )
  let go = agent_loop.said(agent_loop.user_message("go"))
  assert agent_loop.run_turn(ports, config, [go]).end
    == agent_loop.TurnFinished("done")
  let assert Ok(first) = process.receive(asked, within: 0)
  let assert Ok(second) = process.receive(asked, within: 0)
  [first, second]
}

pub fn the_next_request_gives_the_reasoning_back_test() -> Nil {
  let assert [#(first, _), #(second, _)] = requests("I must read")
  assert !string.contains(first, "reasoning_content")
  assert string.contains(second, "\"reasoning_content\":\"I must read\"")
}

pub fn the_reasoning_takes_room_of_the_output_test() -> Nil {
  let assert [_, #(_, without)] = requests("")
  let assert [_, #(_, with)] = requests(string.repeat("x", 4000))
  // A thousand tokens and a tenth for the tokenizer.
  assert without - with == 1100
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
            assistant: fn(text, _, _) { "assistant " <> text },
            tool_result: fn(_, content, _) { "result " <> content },
          )
        },
        dispatched: fn(id) { "started " <> id },
        held: fn(id) { "held " <> id },
      ),
      ..read_journal(rest)
    ]
  }
}
