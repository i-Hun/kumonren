//// Keyed foreground calls against an inert launcher, through the turn worker.

import agent_loop
import engine/fake_hub
import engine/fake_sandbox
import engine/hub_client.{type Call}
import engine/journal
import engine/launcher
import engine/personal_script
import engine/plugins
import engine/project_context
import engine/turn
import gleam/bit_array
import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string

const command = "kumonren-get ./inert-fixture"

const commands = "http://launcher/v1/sandboxes/local/commands"

const resume = "http://launcher/v1/sandboxes/local/keyed-resume"

const output =
  "{\"exit_code\":0,\"timed_out\":false,\"cut\":false,\"output\":\"204\"}"

const sandbox =
  hub_client.Sandbox(
    url: "http://launcher",
    name: "local",
    key: "key",
    home: hub_client.OneTurn,
  )

const claimed =
  hub_client.Turn(..personal_script.claimed, sandbox: Some(sandbox))

pub fn pending_foreground_call_and_fresh_resumes_use_the_same_id_test() -> Nil {
  let seen = process.new_subject()
  let model_input = process.new_subject()
  let hub =
    personal_script.hub(
      model_input,
      model: fn(call) {
        case call.key {
          "model-1" ->
            personal_script.asks_with("bash", [
              #("command", json.string(command)),
              #("timeout", json.int(5)),
              #("call_id", json.string("not-the-journal-id")),
            ])
          _ -> personal_script.says("done")
        }
      },
      renew: fn() { personal_script.renewed },
    )
  assert run(hub, seen, Ok(#(202, ""))) == turn.Waiting
  let assert [initial] = personal_script.received(seen)
  assert initial.method == launcher.Post
  assert initial.url == commands
  assert initial.body
    == "{\"command\":\"kumonren-get ./inert-fixture\",\"timeout_seconds\":5,\"call_id\":\"call\"}"

  assert run(hub, seen, Ok(#(202, ""))) == turn.Waiting
  assert run(hub, seen, Ok(#(200, output))) == turn.Answered
  let assert [pending, completed] = personal_script.received(seen)
  assert_resume(pending)
  assert_resume(completed)
  assert personal_script.received(model_input)
    == [
      "model-1",
      "started",
      "wait",
      "started",
      "wait",
      "started",
      "model-2",
      "finish",
    ]
}

pub fn a_started_call_with_no_result_only_uses_the_resume_route_test() -> Nil {
  use #(reply, uncertain) <- list.each([
    #(Ok(#(404, "{\"error\":\"not_found\"}")), False),
    #(Ok(#(403, "{\"error\":\"denied\"}")), False),
    #(Ok(#(403, "")), False),
    #(Ok(#(503, "")), True),
    #(Ok(#(200, "not an output")), True),
    #(Ok(#(200, string.replace(output, "204", "not a status"))), True),
    #(fake_hub.no_reply, True),
  ])
  let seen = process.new_subject()
  let model_input = process.new_subject()
  let hub = recovering(command, model_input)
  assert run(hub, seen, reply) == turn.Answered
  let assert [call] = personal_script.received(seen)
  assert_resume(call)
  let assert [input] = personal_script.received(model_input)
  assert contains_unknown(input) == uncertain
}

pub fn an_uncertain_initial_keyed_command_does_not_start_or_retry_the_sandbox_test() -> Nil {
  let seen = process.new_subject()
  let send = asking(command)
  assert run(send, seen, Ok(#(503, "{\"error\":\"outcome_unknown\"}")))
    == turn.Answered
  let assert [call] = personal_script.received(seen)
  assert call.url == commands
  assert json.parse(call.body, decode.at(["call_id"], decode.string))
    == Ok("call")
}

pub fn a_keyed_command_that_did_not_run_can_start_the_sandbox_once_test() -> Nil {
  let seen = process.new_subject()
  let transport = fn(call: launcher.Call) {
    process.send(seen, call)
    case call.method {
      launcher.Put -> Ok(#(204, ""))
      launcher.Get | launcher.Post -> Ok(#(409, "{\"error\":\"not_running\"}"))
    }
  }
  let launcher = launcher.over(transport, sandbox)
  assert personal_script.run_turn(asking(command), launcher, claimed)
    == turn.Answered
  let assert [first, start, last] = personal_script.received(seen)
  assert first.url == commands
  assert start.method == launcher.Put
  assert last == first
}

pub fn only_the_exact_foreground_prefix_gets_a_wire_id_test() -> Nil {
  use #(command, background) <- list.each([
    #("kumonren-get", False),
    #(" " <> command, False),
    #("kumonren-get\t./inert-fixture", False),
    #(command, True),
  ])
  let seen = process.new_subject()
  let send =
    personal_script.hub(
      process.new_subject(),
      model: fn(call) {
        case call.key {
          "model-1" ->
            personal_script.asks_with("bash", [
              #("command", json.string(command)),
              #("background", json.bool(background)),
            ])
          _ -> personal_script.says("done")
        }
      },
      renew: fn() { personal_script.renewed },
    )
  assert run(send, seen, Ok(#(200, output))) == turn.Answered
  let assert [call] = personal_script.received(seen)
  assert call.url == commands
  let assert Error(_) =
    json.parse(call.body, decode.at(["call_id"], decode.string))
  Nil
}

pub fn an_unknown_ordinary_bash_is_not_recovered_or_run_again_test() -> Nil {
  let seen = process.new_subject()
  let model_input = process.new_subject()
  let hub = recovering("printf inert", model_input)
  assert run(hub, seen, Ok(#(200, output))) == turn.Answered
  assert personal_script.received(seen) == []
  let assert [input] = personal_script.received(model_input)
  assert contains_unknown(input)
}

pub fn the_initial_hook_can_rewrite_bash_but_recovery_does_not_run_it_test() -> Nil {
  let hub = asking(command)
  let seen = process.new_subject()
  let rewritten = "kumonren-get ./other-inert-fixture"
  assert with_hook(hub, seen, change_command(rewritten)) == turn.Waiting
  let assert [hook, producer] = personal_script.received(seen)
  assert string.contains(hook.body, "inert-hook-sentinel")
  assert producer.url == commands
  assert json.parse(producer.body, decode.at(["command"], decode.string))
    == Ok(rewritten)
  assert json.parse(producer.body, decode.at(["call_id"], decode.string))
    == Ok("call")
  assert with_hook(hub, seen, "{\"block\":\"do not run\"}") == turn.Answered
  let assert [resumed] = personal_script.received(seen)
  assert_resume(resumed)
}

pub fn rewriting_across_the_keyed_boundary_refuses_instead_of_losing_recovery_test() -> Nil {
  use #(original, replacement) <- list.each([
    #(command, "printf inert"),
    #("printf inert", command),
  ])
  let seen = process.new_subject()
  assert with_hook(asking(original), seen, change_command(replacement))
    == turn.Answered
  let assert [hook] = personal_script.received(seen)
  assert string.contains(hook.body, "inert-hook-sentinel")
}

fn asking(command: String) -> hub_client.Send {
  personal_script.hub(
    process.new_subject(),
    model: fn(call) {
      case call.key {
        "model-1" -> personal_script.bash(command)
        _ -> personal_script.says("done")
      }
    },
    renew: fn() { personal_script.renewed },
  )
}

fn change_command(command: String) -> String {
  json.object([
    #("arguments", json.object([#("command", json.string(command))])),
  ])
  |> json.to_string
}

fn with_hook(
  send: hub_client.Send,
  seen: Subject(launcher.Call),
  verdict: String,
) -> turn.End {
  let sandbox = hub_client.Sandbox(..sandbox, home: hub_client.Kept)
  let load = plugins.load_command()
  let guidance = project_context.guidance_command()
  let launcher =
    launcher.over(
      fn(call) {
        case call.url {
          url if url == resume -> {
            process.send(seen, call)
            Ok(#(200, output))
          }
          _ -> {
            let assert Ok(command) =
              json.parse(call.body, decode.at(["command"], decode.string))
            case command {
              _ if command == load -> {
                let manifest =
                  "{\"hooks\":{\"before_tool\":{\"command\":\"inert-hook-sentinel\"}}}"
                printed(
                  "kumonren-plugin stub "
                  <> bit_array.base64_encode(<<manifest:utf8>>, True),
                )
              }
              _ if command == guidance -> printed("")
              _ ->
                case fake_sandbox.is_checkpoint(command) {
                  True -> printed("")
                  False -> {
                    process.send(seen, call)
                    case string.contains(command, "inert-hook-sentinel") {
                      True -> printed("kumonren-hook\n" <> verdict)
                      False -> Ok(#(202, ""))
                    }
                  }
                }
            }
          }
        }
      },
      sandbox,
    )
  personal_script.run_turn(
    send,
    launcher,
    hub_client.Turn(..claimed, sandbox: Some(sandbox)),
  )
}

fn printed(text: String) -> fake_hub.Reply {
  Ok(#(
    200,
    json.to_string(
      json.object([
        #("exit_code", json.int(0)),
        #("timed_out", json.bool(False)),
        #("cut", json.bool(False)),
        #("output", json.string(text)),
      ]),
    ),
  ))
}

fn assert_resume(call: launcher.Call) -> Nil {
  assert call.method == launcher.Post
  assert call.url == resume
  assert call.body == "{\"call_id\":\"call\"}"
}

fn run(
  send: hub_client.Send,
  seen: Subject(launcher.Call),
  reply: fake_hub.Reply,
) -> turn.End {
  let transport = fn(call) {
    process.send(seen, call)
    reply
  }
  personal_script.run_turn(send, launcher.over(transport, sandbox), claimed)
}

fn recovering(
  command: String,
  model_input: Subject(String),
) -> hub_client.Send {
  let hub =
    fake_hub.start(fn(action, call: Call) {
      case action {
        "model-calls" -> {
          process.send(model_input, call.body)
          personal_script.says("done")
        }
        "renew" -> personal_script.renewed
        _ -> Ok(#(200, "{\"state\":\"done\"}"))
      }
    })
  let call =
    agent_loop.tool_call(
      id: "call",
      name: "bash",
      arguments: json.object([#("command", json.string(command))])
        |> json.to_string,
    )
  assert journal.record(
      hub.send,
      claimed,
      0,
      [
        agent_loop.said(agent_loop.user_message("inert fixture")),
        agent_loop.said(agent_loop.assistant_message("", "", [call])),
      ],
      journal.Record,
      [],
    )
    == Ok(Nil)
  assert journal.record(
      hub.send,
      claimed,
      2,
      [agent_loop.dispatched("call")],
      journal.Record,
      [],
    )
    == Ok(Nil)
  hub.send
}

fn contains_unknown(body: String) -> Bool {
  let assert Ok(input) = json.parse(body, decode.at(["input"], decode.string))
  let result = decode.at(["content"], decode.string)
  let assert Ok(messages) =
    json.parse(input, decode.at(["messages"], decode.list(result)))
  list.any(messages, agent_loop.sandbox_outcome_unknown)
}
