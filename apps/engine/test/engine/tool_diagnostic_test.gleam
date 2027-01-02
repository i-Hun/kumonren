import agent_loop
import engine/fake_hub
import engine/hub_client.{type Call, Turn}
import engine/model
import engine/personal_script
import engine/send_tool
import engine/turn
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/string

const details = "Synthetic integration diagnostic"

const baseline = "Tool failed"

fn reply(text: String, calls: List(json.Json)) -> fake_hub.Reply {
  let output =
    json.object([
      #("content", json.string(text)),
      #("tool_calls", json.preprocessed_array(calls)),
    ])
    |> json.to_string
  Ok(#(200, json.to_string(json.object([#("output", json.string(output))]))))
}

pub fn model_mcp_diagnostics_travel_separately_from_the_journal_and_input_test() -> Nil {
  let hub =
    fake_hub.start(fn(action, call) {
      case action, call.key {
        "model-calls", "model-1" ->
          reply("", [
            json.object([
              #("id", json.string("c")),
              #("name", json.string("call_tool")),
              #(
                "arguments",
                json.string("{\"tool\":\"sample.lookup\",\"arguments\":{}}"),
              ),
            ]),
          ])
        "model-calls", "model-2" -> reply("", [])
        "model-calls", _ -> reply("done", [])
        "send", _ ->
          Ok(#(
            200,
            json.to_string(
              json.object([
                #("state", json.string("done")),
                #("content", json.string(baseline)),
                #("diagnostic", json.string(details)),
              ]),
            ),
          ))
        "finish", _ -> Ok(#(200, "{}"))
        _, _ -> fake_hub.no_reply
      }
    })
  let claimed =
    Turn(..personal_script.claimed, sandbox: None, tools: ["call_tool"])
  assert fake_hub.run(hub.send, claimed) == turn.Answered
  let calls = hub.calls()
  let assert [first, next, following] =
    list.filter(calls, fn(call) { fake_hub.action(call) == "model-calls" })
  assert string.contains(first.body, "\"tool_diagnostics\":[]")
  assert string.contains(
    next.body,
    "\"tool_diagnostics\":[{\"call_id\":\"c\",\"text\":\"" <> details <> "\"}]",
  )
  assert string.contains(
    next.body,
    "\\\"content\\\":\\\"" <> baseline <> "\\\"",
  )
  assert string.contains(following.body, "\"tool_diagnostics\":[]")
  assert !string.contains(following.body, details)
  let saved = list.filter(calls, fn(call) { fake_hub.action(call) == "events" })
  assert list.any(saved, fn(call) {
    string.contains(call.body, "\"content\":\"" <> baseline <> "\"")
  })
  assert list.all(saved, fn(call) { !string.contains(call.body, details) })
  process.kill(hub.pid)
}

pub fn authorizing_the_first_compact_copy_uses_the_projected_size_test() -> Nil {
  let initial =
    "{\"state\":\"ready\",\"status_line\":true,\"messages\":[{\"kind\":\"assistant\",\"text\":\"\",\"tool_calls\":[{\"id\":\"c\",\"name\":\"call_tool\",\"arguments\":\"{}\"}]},{\"kind\":\"tool_result\",\"call_id\":\"c\",\"content\":\""
    <> baseline
    <> "\"},{\"kind\":\"user\",\"text\":\"Synthetic turn status\"}]}"
  let requests = process.new_subject()
  let send = fn(call: Call) {
    case call.key {
      "context" -> Ok(#(200, initial))
      "model-2" -> {
        process.send(requests, call.body)
        Ok(#(409, "{\"error\":\"context_overflow\"}"))
      }
      "model-2-compact-1" -> {
        process.send(requests, call.body)
        reply("done", [])
      }
      _ -> panic as "unexpected hub request"
    }
  }
  let mcp = agent_loop.tool_call("c", "call_tool", "{}")
  let complete = fn(request: agent_loop.ModelRequest) {
    case request.number {
      1 -> Ok(agent_loop.completion("", "", [mcp], agent_loop.tool_use))
      _ ->
        model.complete(send, personal_script.claimed, request, 0, fn() { False })
    }
  }
  let ports =
    agent_loop.turn_ports(
      complete:,
      record: fn(_, _, _) { Ok(Nil) },
      execute: fn(_) {
        [agent_loop.returned_with_diagnostic("c", baseline, details)]
      },
      control: agent_loop.continue_turn,
      steering: fn() { Ok([]) },
      steer_policy: agent_loop.skip_batches,
    )
  let tools = [agent_loop.shared_tool("call_tool", "MCP", json.object([]))]
  let config = agent_loop.turn_config(tools, 3, 0, 0)
  let result = agent_loop.run_turn(ports, config, [])
  assert result.end == agent_loop.TurnFinished("done")
  let assert Ok(first) = process.receive(requests, within: 0)
  let assert Ok(retry) = process.receive(requests, within: 0)
  assert string.contains(first, details)
  assert string.contains(first, "Synthetic turn status")
  assert !string.contains(retry, "tool_diagnostics")
}

pub fn whole_script_and_non_mcp_calls_keep_the_baseline_test() -> Nil {
  let send = fn(_: Call) {
    Ok(#(
      200,
      "{\"state\":\"done\",\"content\":\"baseline\",\"diagnostic\":\"transient\"}",
    ))
  }
  let mcp = agent_loop.tool_call("c", "call_tool", "{}")
  let other = agent_loop.tool_call("c", "describe_tool", "{}")
  let turn = personal_script.claimed
  assert send_tool.request(send, turn, mcp, whole: True)
    == send_tool.Done("baseline")
  assert send_tool.script_request(send, turn, mcp) == send_tool.Done("baseline")
  assert send_tool.model_request(send, turn, other)
    == #(send_tool.Done("baseline"), None)
}
