import agent_loop as loop
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{None}

const details = "Synthetic service diagnostic"

const baseline = "Tool failed"

fn run(
  entries: List(loop.TurnEntry),
  complete: fn(loop.ModelRequest) -> Result(loop.Completion, loop.PortError),
  execute: fn(List(loop.ToolCall)) -> List(loop.ToolReport),
) -> loop.TurnResult {
  let ports =
    loop.turn_ports(
      complete:,
      record: fn(_, _, _) { Ok(Nil) },
      execute:,
      control: loop.continue_turn,
      steering: fn() { Ok([]) },
      steer_policy: loop.skip_batches,
    )
  let tools = [loop.shared_tool("call_tool", "MCP", json.object([]))]
  loop.run_turn(ports, loop.turn_config(tools, 5, 0, 0), entries)
}

pub fn only_the_next_request_gets_the_accepted_diagnostic_test() -> Nil {
  let requests = process.new_subject()
  let call = loop.tool_call("c", "call_tool", "{}")
  let invalid = loop.tool_call("bad", "call_tool", "[]")
  let user = loop.said(loop.user_message("Start"))
  let turn =
    run(
      [user],
      fn(request) {
        process.send(requests, request)
        case request.number {
          1 -> Ok(loop.completion("", "", [call, invalid], loop.tool_use))
          2 -> Ok(loop.completion("", "", [], loop.stopped))
          _ -> Ok(loop.completion("done", "", [], loop.stopped))
        }
      },
      fn(_) {
        [
          loop.returned_with_diagnostic("c", "superseded", "old"),
          loop.returned_with_diagnostic("c", baseline, details),
          loop.returned_with_diagnostic("absent", "extra", "unexpected"),
          loop.returned_with_diagnostic("bad", "invalid", "unexpected"),
        ]
      },
    )
  assert turn.end == loop.TurnFinished("done")
  let assert Ok(first) = process.receive(requests, 0)
  let assert Ok(next) = process.receive(requests, 0)
  let assert Ok(following) = process.receive(requests, 0)
  assert loop.tool_diagnostics(first, first.messages) == []
  assert loop.tool_diagnostics(next, next.messages) == [#("c", details)]
  assert loop.tool_diagnostics(following, following.messages) == []
  let result = loop.tool_result_message("c", baseline, None)
  assert list.contains(next.messages, result)
  assert list.contains(turn.entries, loop.said(result))
  let saved = list.take(turn.entries, 5)
  let resumed =
    run(
      saved,
      fn(request) {
        assert loop.tool_diagnostics(request, request.messages) == []
        Ok(loop.completion("done", "", [], loop.stopped))
      },
      fn(_) { panic as "already journaled" },
    )
  assert resumed.end == loop.TurnFinished("done")
}

pub fn a_result_from_an_older_batch_in_the_prepared_copy_is_not_enriched_test() -> Nil {
  let fresh = loop.tool_call("reused", "call_tool", "{\"name\":\"fresh\"}")
  let old = loop.tool_call("reused", "call_tool", "{\"name\":\"old\"}")
  let answer = loop.tool_result_message("reused", baseline, None)
  let old_reply = loop.assistant_message("", "", [old])
  let turn =
    run(
      [loop.said(loop.user_message("Current turn"))],
      fn(request) {
        case request.number {
          1 -> Ok(loop.completion("", "", [fresh], loop.tool_use))
          _ -> {
            assert loop.tool_diagnostics(request, [old_reply, answer]) == []
            assert loop.tool_diagnostics(request, [
                old_reply,
                answer,
                ..request.messages
              ])
              == []
            assert loop.tool_diagnostics(request, request.messages)
              == [#("reused", details)]
            let retold = loop.tool_result_message("reused", "[retold]", None)
            let current = loop.assistant_message("", "", [fresh])
            assert loop.tool_diagnostics(request, [current, retold]) == []
            Ok(loop.completion("done", "", [], loop.stopped))
          }
        }
      },
      fn(_) { [loop.returned_with_diagnostic("reused", baseline, details)] },
    )
  assert turn.end == loop.TurnFinished("done")
}
