//// Run real sandbox commands in a fresh local home with the public turn port.

import agent_loop
import engine/fake_hub
import engine/fake_sandbox
import engine/hub_client.{type Call, type Send, type Turn, Turn}
import engine/launcher.{type Launcher}
import engine/personal_script
import engine/turn
import ffi
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/int
import gleam/io
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import shellout

pub fn home(check: fn(fake_sandbox.Fake) -> Nil) -> Nil {
  use fake, _ <- home_with_directory
  check(fake)
}

pub fn home_with_directory(check: fn(fake_sandbox.Fake, String) -> Nil) -> Nil {
  let assert Ok(made) =
    shellout.command(
      run: "mktemp",
      with: ["-d", "-p", "build", "script.XXXXXXXX"],
      in: ".",
      opt: [],
    )
  let directory = string.trim(made)
  let seen = process.new_subject()
  let fake = {
    use command <- fake_sandbox.start(in: launcher.Running, seen:)
    case shell(directory, command) {
      Ok(output) -> fake_sandbox.printed(output)
      Error(#(exit_code, text)) ->
        fake_sandbox.Now(
          Ok(agent_loop.sandbox_output(
            text:,
            exit_code:,
            ending: agent_loop.exited,
            extent: agent_loop.whole,
          )),
        )
    }
  }
  let finish = cleanup_after_check(fake.pid, directory)
  check(fake, directory)
  let assert True = process.call(finish, 10_000, fn(reply) { reply })
  Nil
}

/// EUnit may interrupt the test before it gets back to `home`. In that case
/// the monitor still closes the sandbox and asks its own runner to exit.
fn cleanup_after_check(
  fake: process.Pid,
  directory: String,
) -> process.Subject(process.Subject(Bool)) {
  let owner = process.self()
  let ready = process.new_subject()
  process.spawn_unlinked(fn() {
    let finish = process.new_subject()
    let ended = process.monitor(owner)
    let events =
      process.new_selector()
      |> process.select_map(finish, Some)
      |> process.select_specific_monitor(ended, fn(_) { None })
    process.send(ready, finish)
    let reply = process.selector_receive_forever(events)
    process.kill(fake)
    let cleaned = case cancel(directory) {
      Ok(_) ->
        shellout.command(run: "rm", with: ["-rf", directory], in: ".", opt: [])
        |> result.is_ok
      Error(_) -> False
    }
    case reply {
      Some(reply) -> process.send(reply, cleaned)
      None -> Nil
    }
  })
  process.receive_forever(ready)
}

/// Cancel via the private mailbox, never by signalling a PID from the test.
pub fn cancel(directory: String) -> Result(String, #(Int, String)) {
  shell(
    directory,
    "[ ! -L .kumonren ] && [ ! -L .kumonren/scripts ] || exit 1
for box in .kumonren/scripts/*; do
  [ -d \"$box\" ] && [ ! -L \"$box\" ] || continue
  [ -f \"$box/live\" ] && [ ! -L \"$box/live\" ] || continue
  side=$(mktemp \"$box/.fixture-cancel.XXXXXXXX\") || exit 1
  mv -fT -- \"$side\" \"$box/cancel\" && flock -w 4 \"$box/live\" true || exit 1
done
",
  )
}

pub fn shell(
  directory: String,
  command: String,
) -> Result(String, #(Int, String)) {
  shellout.command(run: "sh", with: ["-c", command], in: directory, opt: [])
}

/// The model runs the program once and ends the turn.
pub fn hub(script: String, answer: fn(Call) -> fake_hub.Reply) -> fake_hub.Hub {
  use action, call <- fake_hub.start
  case action, call.key {
    "model-calls", "model-1" ->
      personal_script.asks_with("run_script", [
        #("script", json.string(script)),
      ])
    "model-calls", _ -> personal_script.says("finished")
    "send", _ -> answer(call)
    "renew", _ -> personal_script.renewed
    _, _ -> Ok(#(200, "{\"state\":\"done\"}"))
  }
}

pub fn run(hub: fake_hub.Hub, fake: fake_sandbox.Fake) -> turn.End {
  run_with(hub.send, fake.launcher)
}

pub fn run_with(send: Send, launcher: Launcher) -> turn.End {
  run_claim(send, launcher, personal_script.claimed.token)
}

pub fn run_claim(send: Send, launcher: Launcher, token: String) -> turn.End {
  run_turn(send, launcher, Turn(..personal_script.claimed, token:))
}

pub fn run_turn(send: Send, launcher: Launcher, claim: Turn) -> turn.End {
  turn.run_with(
    send,
    fn(_) { launcher },
    Turn(..claim, tools: ["call_tool", "call_tools"]),
    model_pause_ms: 0,
    stop_limit_ms: 0,
    steer_policy: agent_loop.skip_batches,
    draining: fn() { False },
  )
}

pub fn field(call: Call, name: String) -> String {
  let assert Ok(value) = json.parse(call.body, decode.at([name], decode.string))
  value
}

pub fn sent(hub: fake_hub.Hub) -> List(#(String, String)) {
  hub.calls()
  |> list.filter(fn(call) { fake_hub.action(call) == "send" })
  |> list.map(fn(call) { #(field(call, "call_id"), field(call, "arguments")) })
}

/// What the model hears after the call.
pub fn told(hub: fake_hub.Hub) -> String {
  let assert Ok(call) =
    hub.calls()
    |> list.filter(fn(call) { fake_hub.action(call) == "model-calls" })
    |> list.last
  field(call, "input")
}

pub fn done(content: String) -> fake_hub.Reply {
  let body =
    json.object([
      #("state", json.string("done")),
      #("content", json.string(content)),
    ])
  Ok(#(200, json.to_string(body)))
}

pub fn answered(text: String) -> fake_hub.Reply {
  done(json.to_string(json.object([#("answer", json.string(text))])))
}

pub const waiting = Ok(#(200, "{\"state\":\"waiting\"}"))

/// Opt-in benchmark: from apps/engine, run
/// `gleam run -m engine/script_calls_fixture`. Copy this fixture unchanged to
/// the old implementation for comparison; there is no timing assertion.
pub fn main() -> Nil {
  use fake <- home
  let hub =
    hub(
      "for number in range(50):
    call_tool('catalog/read', {'id': number})
print('benchmark complete')
",
      fn(_) { answered("ok") },
    )
  let started = ffi.monotonic_ms()
  assert run(hub, fake) == turn.Answered
  let elapsed = ffi.monotonic_ms() - started
  assert list.length(sent(hub)) == 50
  assert string.contains(told(hub), "benchmark complete")
  io.println("50 child calls: " <> int.to_string(elapsed) <> " ms")
}
