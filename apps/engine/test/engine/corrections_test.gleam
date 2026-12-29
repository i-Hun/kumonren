import agent_loop
import engine/fake_hub.{type Hub}
import engine/fake_sandbox
import engine/hub_client.{type Call, type Send}
import engine/journal
import engine/launcher
import engine/personal_script
import engine/turn
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/string

/// The messages stay pending from the given request until the journal includes
/// them. Their sequence numbers need not be consecutive.
fn corrections_after(hub: Hub, key: String) -> Send {
  fn(call: Call) {
    case fake_hub.action(call) {
      "steering" -> {
        assert call.path == "/internal/v1/turns/t1/steering"
        assert call.token == personal_script.claimed.token
        assert call.key == "steering" && call.body == "{}"
        let calls = hub.calls()
        let arrived = list.any(calls, fn(c) { c.key == key })
        let recorded =
          list.any(calls, fn(c) {
            fake_hub.action(c) == "events"
            && string.contains(c.body, "New task")
          })
        case arrived && !recorded {
          True ->
            Ok(#(
              200,
              "{\"messages\":[{\"sequence\":2,\"text\":\"New task\"},{\"sequence\":4,\"text\":\"In French\"}]}",
            ))
          False -> hub.send(call)
        }
      }
      _ -> hub.send(call)
    }
  }
}

fn events(hub: Hub, key: String) -> List(#(String, Int, String, String)) {
  let assert Ok(call) = list.find(hub.calls(), fn(c) { c.key == key })
  let event = {
    use kind <- decode.field("kind", decode.string)
    use sequence <- decode.optional_field("sequence", 0, decode.int)
    use text <- decode.optional_field("text", "", decode.string)
    use id <- decode.optional_field("call_id", "", decode.string)
    decode.success(#(kind, sequence, text, id))
  }
  let assert Ok(events) =
    json.parse(call.body, decode.at(["events"], decode.list(event)))
  events
}

const corrections = [
  #("user", 2, "New task", ""),
  #("user", 4, "In French", ""),
]

pub fn a_correction_racing_finish_continues_the_same_turn_test() -> Nil {
  let attempt = fake_hub.counter()
  let hub =
    fake_hub.start(fn(action, call) {
      case action, call.key {
        "model-calls", "model-1" -> personal_script.says("Old answer")
        "model-calls", "model-2" -> personal_script.says("Bonjour")
        "finish", _ ->
          case attempt() {
            1 -> Ok(#(409, "{\"error\":\"steering_pending\"}"))
            _ -> Ok(#(200, "{}"))
          }
        _, _ -> Ok(#(200, "{}"))
      }
    })
  let send = corrections_after(hub, "finish")
  assert fake_hub.run(send, personal_script.claimed) == turn.Answered
  let calls =
    list.filter(hub.calls(), fn(c) {
      !list.contains(["steering", "context", "renew"], c.key)
    })
  let assert [_, _, _, _, first, _, next, _, last] = calls
  assert list.map(calls, fn(c) { c.key })
    == [
      "history", "journal-0", "model-1", "journal-2", "finish", "journal-3",
      "model-2", "journal-5", "finish",
    ]
  assert events(hub, "journal-3") == corrections
  assert string.contains(first.body, "Old answer")
  assert string.contains(next.body, "Old answer")
  assert string.contains(next.body, "In French")
  assert string.contains(last.body, "Bonjour")
}

/// Resume after the first tool result, with a command not yet started.
pub fn the_policy_decides_whether_the_remaining_command_runs_test() -> Nil {
  use steer_policy <- list.each([
    agent_loop.skip_batches,
    agent_loop.finish_batches,
  ])
  let hub =
    fake_hub.start(fn(action, _) {
      case action {
        "model-calls" -> personal_script.says("Bonjour")
        _ -> Ok(#(200, "{}"))
      }
    })
  let calls = [
    agent_loop.tool_call("a", "read", "{\"path\":\"a\"}"),
    agent_loop.tool_call("b", "bash", "{\"command\":\"work\"}"),
  ]
  let previous = [
    agent_loop.said(agent_loop.user_message("Start")),
    agent_loop.said(agent_loop.assistant_message("", "", calls)),
  ]
  let started = [agent_loop.dispatched("a")]
  let results = [
    agent_loop.said(agent_loop.tool_result_message("a", "original", None)),
  ]
  assert journal.record(
      hub.send,
      personal_script.claimed,
      0,
      previous,
      journal.Record,
      [],
    )
    == Ok(Nil)
  assert journal.record(
      hub.send,
      personal_script.claimed,
      2,
      started,
      journal.Record,
      [],
    )
    == Ok(Nil)
  assert journal.record(
      hub.send,
      personal_script.claimed,
      3,
      results,
      journal.Record,
      [],
    )
    == Ok(Nil)
  let commands = process.new_subject()
  let fake =
    fake_sandbox.start(in: launcher.Running, seen: commands, answer: fn(_) {
      fake_sandbox.printed("done")
    })
  let end =
    turn.run_with(
      corrections_after(hub, "journal-3"),
      fn(_) { fake.launcher },
      personal_script.claimed,
      model_pause_ms: 0,
      stop_limit_ms: 0,
      steer_policy:,
      draining: fn() { False },
    )
  assert end == turn.Answered
  case steer_policy == agent_loop.finish_batches {
    True -> {
      assert fake_sandbox.received(commands) == ["work"]
      assert events(hub, "journal-5") == [#("tool_result", 0, "", "b")]
      assert events(hub, "journal-6") == corrections
    }
    False -> {
      assert fake_sandbox.received(commands) == []
      assert events(hub, "journal-4")
        == [#("tool_result", 0, "", "b"), ..corrections]
    }
  }
}
