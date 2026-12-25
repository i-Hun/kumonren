//// A turn of the personal agent for the tests: what the hub gives, and a hub
//// that keeps the journal and tells in which order things happened.

import engine/fake_hub
import engine/fake_sandbox.{type Fake}
import engine/hub_client.{type Call, type Send}
import engine/launcher.{type Launcher}
import engine/model_profile
import engine/turn
import gleam/erlang/process.{type Subject}
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string

/// Its renewals come every second.
pub const claimed =
  hub_client.Turn(
    check: None,
    sees_images: False,
    agent: None,
    profile: model_profile.Guided,
    id: "t1",
    token: "turn-token",
    model: "m",
    reports: [],
    claim_seconds: 3,
    question: "Prove it",
    tools: [],
    sandbox: Some(
      hub_client.Sandbox(
        url: "http://launcher",
        name: "local",
        key: "key",
        home: hub_client.Kept,
      ),
    ),
  )

pub const turn_stopped = Ok(#(409, "{\"error\":\"turn_stopped\"}"))

pub const renewed = Ok(#(200, "{\"state\":\"running\"}"))

/// Serves the journal and reports every other request by its key to `seen`, and
/// each record that marks calls as started.
pub fn hub(
  seen: Subject(String),
  model model: fn(Call) -> fake_hub.Reply,
  renew renew: fn() -> fake_hub.Reply,
) -> Send {
  let kept = fake_hub.start(fn(_, _) { Error(Nil) })
  fn(call: Call) {
    case fake_hub.action(call) {
      "events" -> {
        case string.contains(call.body, "\"kind\":\"started\"") {
          True -> process.send(seen, "started")
          False -> Nil
        }
        kept.send(call)
      }
      "history" | "context" | "steering" -> kept.send(call)
      "renew" -> renew()
      "model-calls" -> {
        process.send(seen, call.key)
        model(call)
      }
      _ -> {
        process.send(seen, call.key)
        Ok(#(200, "{\"state\":\"done\"}"))
      }
    }
  }
}

pub fn run(send: Send, launcher: Launcher) -> turn.End {
  run_within(send, launcher, 5000)
}

pub fn run_within(
  send: Send,
  launcher: Launcher,
  stop_limit_ms: Int,
) -> turn.End {
  turn.run_with(
    send,
    fn(_) { launcher },
    claimed,
    model_pause_ms: 0,
    stop_limit_ms:,
    finish_batches: False,
    draining: fn() { False },
  )
}

/// A model answer with one call.
pub fn asks(
  name: String,
  arguments: List(#(String, String)),
) -> fake_hub.Reply {
  list.map(arguments, fn(argument) { #(argument.0, json.string(argument.1)) })
  |> asks_with(name, _)
}

pub fn asks_with(
  name: String,
  arguments: List(#(String, json.Json)),
) -> fake_hub.Reply {
  let arguments = json.object(arguments) |> json.to_string
  output(
    "",
    [
      json.object([
        #("id", json.string("call")),
        #("name", json.string(name)),
        #("arguments", json.string(arguments)),
      ]),
    ],
    cut: False,
  )
}

pub fn bash(command: String) -> fake_hub.Reply {
  asks("bash", [#("command", command)])
}

pub fn says(text: String) -> fake_hub.Reply {
  output(text, [], cut: False)
}

/// A text that the output limit cut.
pub fn says_half(text: String) -> fake_hub.Reply {
  output(text, [], cut: True)
}

fn output(
  content: String,
  calls: List(json.Json),
  cut cut: Bool,
) -> fake_hub.Reply {
  let text =
    json.object([
      #("content", json.string(content)),
      #("tool_calls", json.preprocessed_array(calls)),
      #("cut", json.bool(cut)),
    ])
    |> json.to_string
  Ok(#(200, json.to_string(json.object([#("output", json.string(text))]))))
}

pub fn for_a_minute() -> fake_hub.Reply {
  process.sleep(60_000)
  Error(Nil)
}

/// Waits until so many commands hang.
pub fn wait_for(fake: Fake, hanging: Int) -> Nil {
  case fake.hanging() == hanging {
    True -> Nil
    False -> {
      process.sleep(5)
      wait_for(fake, hanging)
    }
  }
}

/// A person stops the turn as soon as so many commands hang.
pub fn stopped_while(fake: Fake, hanging: Int) -> fn() -> fake_hub.Reply {
  fn() {
    case fake.hanging() >= hanging {
      True -> turn_stopped
      False -> renewed
    }
  }
}

pub fn received(seen: Subject(a)) -> List(a) {
  fake_sandbox.received(seen)
}
