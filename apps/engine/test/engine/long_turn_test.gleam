//// The hub holds the configured limit of model requests. The engine has no
//// lower one of its own.

import agent_loop
import engine/fake_sandbox
import engine/launcher
import engine/personal_script
import engine/turn
import gleam/erlang/process
import gleam/string

pub fn a_turn_goes_past_a_hundred_requests_test() -> Nil {
  let seen = process.new_subject()
  let commands = process.new_subject()
  let fake =
    fake_sandbox.start(in: launcher.Running, seen: commands, answer: fn(_) {
      fake_sandbox.printed("")
    })
  let send =
    personal_script.hub(
      seen,
      model: fn(call) {
        case call.key {
          "model-130" -> personal_script.says("done")
          key ->
            personal_script.asks("bash", [
              #("command", "echo " <> string.replace(key, "model-", "")),
            ])
        }
      },
      renew: fn() { personal_script.renewed },
    )
  let end =
    turn.run_with(
      send,
      fn(_) { fake.launcher },
      personal_script.claimed,
      model_pause_ms: 0,
      stop_limit_ms: 0,
      steer_policy: agent_loop.skip_batches,
      draining: fn() { False },
    )
  assert end == turn.Answered
}
