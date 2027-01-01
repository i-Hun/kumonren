//// A turn token lives for minutes and a turn for longer: each renewal gives a
//// new one, and every later request carries the newest.

import agent_loop
import engine/fake_sandbox
import engine/hub_client.{type Call, Call}
import engine/launcher
import engine/personal_script
import engine/turn
import engine/turn_token
import gleam/erlang/process
import gleam/list

pub fn requests_after_a_renewal_carry_its_token_test() -> Nil {
  let seen = process.new_subject()
  let tokens = process.new_subject()
  let commands = process.new_subject()
  let fake =
    fake_sandbox.start(in: launcher.Running, seen: commands, answer: fn(_) {
      fake_sandbox.printed("")
    })
  let hub =
    personal_script.hub(
      seen,
      model: fn(call) {
        process.send(tokens, #(call.key, call.token))
        case call.key {
          "model-1" -> personal_script.asks("bash", [#("command", "true")])
          _ -> personal_script.says("done")
        }
      },
      renew: fn() {
        Ok(#(200, "{\"state\":\"running\",\"token\":\"renewed-token\"}"))
      },
    )
  // The first request outlasts the period of renewal, which is a second.
  let send = fn(call: Call) {
    case call.key {
      "model-1" -> process.sleep(1500)
      _ -> Nil
    }
    hub(call)
  }
  assert turn.run_with(
      send,
      fn(_) { fake.launcher },
      personal_script.claimed,
      model_pause_ms: 0,
      stop_limit_ms: 0,
      steer_policy: agent_loop.skip_batches,
      draining: fn() { False },
    )
    == turn.Answered
  let assert Ok(#("model-1", _)) = process.receive(tokens, 0)
  assert process.receive(tokens, 0) == Ok(#("model-2", "renewed-token"))
}

pub fn only_a_renewal_carries_the_engine_token_test() -> Nil {
  let proof = turn_token.proof("engine-secret")
  let headers = fn(path) { proof(Call(path, "turn", "key", "{}", 1000)) }
  assert headers("/internal/v1/turns/t1/renew")
    == [#("x-kumonren-engine-token", "engine-secret")]
  assert list.all(
    [
      "/internal/v1/turns/claim",
      "/internal/v1/turns/t1/history",
      "/internal/v1/turns/t1/finish",
      "/internal/v1/turns/t1/renewal",
    ],
    fn(path) { headers(path) == [] },
  )
}
