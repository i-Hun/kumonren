import engine/fake_hub
import engine/hub_client.{type Call}
import engine/model_profile
import engine/sending
import engine/turn
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/string

const tools = [
  "browser_open", "browser_read", "browser_click", "browser_type",
  "browser_screenshot", "browser_sign_in",
]

fn claimed() -> hub_client.Turn {
  hub_client.Turn(
    id: "t1",
    token: "turn-token",
    model: "m",
    reports: [],
    claim_seconds: 3,
    question: "Look at the site",
    tools:,
    sandbox: None,
    profile: model_profile.Guided,
    vision: hub_client.SeesImages,
    agent: None,
    check: None,
    script: None,
    own_instructions: "",
    delegation: None,
    worktree: None,
  )
}

/// A model that calls one tool and then answers.
fn hub(tool: String, answer: fake_hub.Reply) -> fake_hub.Hub {
  fake_hub.start(fn(action, call: Call) {
    case action, call.key {
      "model-calls", key -> {
        let calls = case key {
          "model-1" -> [
            json.object([
              #("id", json.string("c1")),
              #("name", json.string(tool)),
              #("arguments", json.string("{}")),
            ]),
          ]
          _ -> []
        }
        let output =
          json.object([
            #("content", json.string("finished")),
            #("tool_calls", json.preprocessed_array(calls)),
          ])
        Ok(#(
          200,
          json.to_string(
            json.object([#("output", json.string(json.to_string(output)))]),
          ),
        ))
      }
      "send", _ -> answer
      "wait", _ -> Ok(#(200, "{}"))
      "finish", _ -> Ok(#(200, "{}"))
      _, _ -> fake_hub.no_reply
    }
  })
}

fn bodies(hub: fake_hub.Hub, action: String) -> List(String) {
  hub.calls()
  |> list.filter(fn(call) { fake_hub.action(call) == action })
  |> list.map(fn(call) { call.body })
}

pub fn the_six_browser_tools_are_offered_as_the_hub_grants_them_test() -> Nil {
  assert list.length(sending.offered(claimed())) == 6
}

pub fn a_lost_answer_of_a_click_is_never_sent_again_test() -> Nil {
  let hub = hub("browser_click", fake_hub.no_reply)
  assert fake_hub.run(hub.send, claimed()) == turn.Answered
  assert list.length(bodies(hub, "send")) == 1
  assert string.contains(
    string.concat(bodies(hub, "events")),
    "outcome unknown",
  )
  process.kill(hub.pid)
}

pub fn a_screenshot_reaches_the_model_as_an_image_test() -> Nil {
  let hub =
    hub(
      "browser_screenshot",
      Ok(#(
        200,
        "{\"state\":\"done\",\"content\":\"a page\",\"image\":\"abc123\"}",
      )),
    )
  assert fake_hub.run(hub.send, claimed()) == turn.Answered
  assert string.contains(string.concat(bodies(hub, "events")), "abc123")
  process.kill(hub.pid)
}

pub fn a_call_that_waits_for_the_person_releases_the_turn_test() -> Nil {
  let hub = hub("browser_sign_in", Ok(#(200, "{\"state\":\"waiting\"}")))
  assert fake_hub.run(hub.send, claimed()) == turn.Waiting
  assert list.length(bodies(hub, "send")) == 1
  assert list.length(bodies(hub, "wait")) == 1
  assert bodies(hub, "finish") == []
  process.kill(hub.pid)
}
