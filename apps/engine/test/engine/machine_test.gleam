import engine/fake_hub
import engine/guidance
import engine/hub_client.{type Call}
import engine/model_profile
import engine/turn
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/string

const claimed =
  hub_client.Turn(
    id: "t1",
    token: "turn-token",
    model: "m",
    reports: [],
    claim_seconds: 3,
    question: "Inspect my machine",
    tools: ["machine_command"],
    sandbox: None,
    profile: model_profile.Guided,
    vision: hub_client.TextOnly,
    agent: None,
    check: None,
    script: None,
    own_instructions: "",
    delegation: None,
    worktree: None,
  )

fn hub(answer: fake_hub.Reply) -> fake_hub.Hub {
  fake_hub.start(fn(action, call: Call) {
    case action, call.key {
      "model-calls", key -> {
        let output = case key {
          "model-1" ->
            json.object([
              #("content", json.string("")),
              #(
                "tool_calls",
                json.preprocessed_array([
                  json.object([
                    #("id", json.string("c1")),
                    #("name", json.string("machine_command")),
                    #("arguments", json.string("{\"command\":\"pwd\"}")),
                  ]),
                  json.object([
                    #("id", json.string("c2")),
                    #("name", json.string("machine_command")),
                    #(
                      "arguments",
                      json.string("{\"command\":\"touch dependent\"}"),
                    ),
                  ]),
                ]),
              ),
            ])
          _ ->
            json.object([
              #("content", json.string("finished")),
              #("tool_calls", json.preprocessed_array([])),
            ])
        }
        Ok(#(
          200,
          json.to_string(
            json.object([#("output", json.string(json.to_string(output)))]),
          ),
        ))
      }
      "send", _ -> answer
      "finish", _ -> Ok(#(200, "{}"))
      _, _ -> fake_hub.no_reply
    }
  })
}

fn events(hub: fake_hub.Hub) -> String {
  hub.calls()
  |> list.filter(fn(call) { fake_hub.action(call) == "events" })
  |> list.map(fn(call) { call.body })
  |> string.concat
}

pub fn a_machine_is_not_described_as_a_sandbox_or_as_unavailable_test() -> Nil {
  let without = guidance.without_sandbox(claimed).prompt
  assert !string.contains(without, "cannot run programs")
  assert string.contains(without, "machine_command")
  assert string.contains(
    guidance.with_sandbox(claimed).prompt,
    "machine_command",
  )
}

pub fn an_unanswered_delivery_stops_dependent_commands_in_the_reply_test() -> Nil {
  let hub =
    hub(Ok(#(200, "{\"state\":\"unknown\",\"content\":\"outcome unknown\"}")))
  assert fake_hub.run(hub.send, claimed) == turn.Answered
  let sent =
    list.filter(hub.calls(), fn(call) { fake_hub.action(call) == "send" })
  assert list.length(sent) == 1
  let assert [first] = sent
  assert string.contains(first.body, "pwd")
  assert string.contains(events(hub), "Not run:")
  process.kill(hub.pid)
}

pub fn lost_connection_never_repeats_the_command_test() -> Nil {
  let hub = hub(fake_hub.no_reply)
  assert fake_hub.run(hub.send, claimed) == turn.Answered
  let assert [sent] =
    list.filter(hub.calls(), fn(call) { fake_hub.action(call) == "send" })
  assert string.contains(sent.body, "machine_command")
  assert string.contains(events(hub), "outcome unknown")
  process.kill(hub.pid)
}

pub fn a_crash_after_dispatch_never_looks_up_by_executing_again_test() -> Nil {
  let hub = hub(fake_hub.no_reply)
  let gate = process.new_subject()
  let dying = fn(call: Call) {
    case fake_hub.action(call) {
      "send" -> {
        process.send(gate, Nil)
        process.sleep_forever()
        fake_hub.no_reply
      }
      _ -> hub.send(call)
    }
  }
  let engine =
    process.spawn_unlinked(fn() {
      let _ = fake_hub.run(dying, claimed)
      Nil
    })
  let assert Ok(Nil) = process.receive(gate, 2000)
  assert string.contains(events(hub), "\"kind\":\"started\"")
  process.kill(engine)
  assert fake_hub.run(hub.send, claimed) == turn.Answered
  assert !list.any(hub.calls(), fn(call) { fake_hub.action(call) == "send" })
  assert string.contains(events(hub), "исход неизвестен")
  process.kill(hub.pid)
}
