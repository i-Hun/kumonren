//// The check command of a goal runs after the model is done, in the sandbox of
//// the turn, and `finish` brings what it gave.

import agent_loop
import engine/fake_hub
import engine/fake_sandbox.{Now}
import engine/hub_client.{type Call}
import engine/launcher
import engine/personal_script
import engine/turn
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string

pub fn the_check_runs_after_the_answer_and_goes_with_finish_test() -> Nil {
  let #(seen, finished) =
    checked(
      Ok(agent_loop.sandbox_output(
        text: "one test is red",
        exit_code: 1,
        timed_out: False,
        cut: False,
      )),
    )
  assert seen == ["model-1", "make test", "finish"]
  let decoder = {
    use exit_code <- decode.field("exit_code", decode.int)
    use output <- decode.field("output", decode.string)
    decode.success(#(exit_code, output))
  }
  assert json.parse(finished, decode.at(["check"], decoder))
    == Ok(#(1, "one test is red"))
}

pub fn a_check_that_timed_out_does_not_pass_test() -> Nil {
  let #(_, finished) =
    checked(
      Ok(agent_loop.sandbox_output(
        text: "",
        exit_code: 0,
        timed_out: True,
        cut: False,
      )),
    )
  assert json.parse(finished, decode.at(["check", "exit_code"], decode.int))
    == Ok(124)
}

pub fn a_sandbox_that_fails_brings_no_check_test() -> Nil {
  let #(_, finished) = checked(Error(agent_loop.sandbox_unavailable()))
  assert !string.contains(finished, "\"check\"")
}

/// A classic card that publishes many things: its second engine goes on from
/// the journal.
pub fn a_restarted_engine_does_not_publish_again_test() -> Nil {
  let seen = process.new_subject()
  let asked = process.new_subject()
  let gate = fake_hub.counter()
  let fake =
    fake_sandbox.start(in: launcher.Running, seen:, answer: fn(_) {
      fake_sandbox.printed("published")
    })
  let send =
    personal_script.hub(
      seen,
      model: fn(call) {
        case call.key {
          "model-1" -> personal_script.bash("publish one")
          _ ->
            case gate() {
              1 -> {
                process.send(asked, Nil)
                personal_script.for_a_minute()
              }
              _ -> personal_script.says("All published")
            }
        }
      },
      renew: fn() { personal_script.renewed },
    )
  let first =
    process.spawn_unlinked(fn() { personal_script.run(send, fake.launcher) })
  let assert Ok(Nil) = process.receive(asked, 5000)
  process.kill(first)
  assert personal_script.run(send, fake.launcher) == turn.Answered
  let commands =
    list.filter(personal_script.received(seen), string.starts_with(_, "publish"))
  assert commands == ["publish one"]
}

fn checked(outcome: fake_sandbox.Outcome) -> #(List(String), String) {
  let seen = process.new_subject()
  let bodies = process.new_subject()
  let fake =
    fake_sandbox.start(in: launcher.Running, seen:, answer: fn(_) {
      Now(outcome)
    })
  let send =
    personal_script.hub(
      seen,
      model: fn(_) { personal_script.says("Done") },
      renew: fn() { personal_script.renewed },
    )
  let send = fn(call: Call) {
    case call.key {
      "finish" -> process.send(bodies, call.body)
      _ -> Nil
    }
    send(call)
  }
  let turn =
    hub_client.Turn(
      ..personal_script.claimed,
      check: Some(hub_client.Check("make test", 300)),
    )
  assert turn.run_with(
      send,
      fn(_) { fake.launcher },
      turn,
      model_pause_ms: 0,
      stop_limit_ms: 5000,
      finish_batches: False,
      draining: fn() { False },
    )
    == turn.Answered
  let assert [body] = personal_script.received(bodies)
  #(personal_script.received(seen), body)
}
