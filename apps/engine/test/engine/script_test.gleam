//// The script of a trigger runs before the model. A script that ends
//// with 0 is the whole turn; any other calls the model with what it printed.
//// A stop of the person ends it too.

import agent_loop
import engine/fake_sandbox.{Hang, Now}
import engine/hub_client.{type Call}
import engine/launcher
import engine/personal_script
import engine/turn
import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import gleam/string

pub fn a_script_that_ends_with_0_calls_no_model_test() -> Nil {
  let #(seen, finished, asked) = run_of(printed("all fine", exit_code: 0))
  assert seen == ["check-disk", "finish"]
  assert asked == []
  assert string.contains(finished, "all fine")
}

pub fn a_keyed_status_cannot_silence_a_trigger_test() -> Nil {
  let turn =
    hub_client.Turn(
      ..scripted(),
      script: Some(hub_client.Check(
        "kumonren-get ./probe",
        5,
        precheck: False,
        blocked_prefix: False,
      )),
    )
  let #(seen, _, asked) = ran(turn, printed("503", exit_code: 0))
  assert seen == ["model-1", "finish"]
  let assert [request] = asked
  assert string.contains(request, "The script could not be run.")
}

pub fn only_the_exact_launcher_prefix_is_reserved_test() -> Nil {
  use command <- list.each([
    " kumonren-get ./probe",
    "kumonren-get\t./probe",
    "kumonren-get",
    "kumonren-get-more",
  ])
  let turn =
    hub_client.Turn(
      ..scripted(),
      script: Some(hub_client.Check(
        command,
        5,
        precheck: False,
        blocked_prefix: False,
      )),
    )
  let #(seen, _, asked) = ran(turn, printed("ok", exit_code: 0))
  assert seen == [command, "finish"]
  assert asked == []
}

pub fn another_end_calls_the_model_with_the_output_test() -> Nil {
  let #(seen, _, asked) = run_of(printed("disk is full", exit_code: 2))
  assert seen == ["check-disk", "model-1", "finish"]
  let assert [request] = asked
  assert string.contains(request, "The script ended with 2")
  assert string.contains(request, "disk is full")
}

pub fn a_script_that_cannot_run_is_no_sign_that_all_is_well_test() -> Nil {
  let #(seen, _, asked) = run_of(Error(agent_loop.sandbox_unavailable))
  assert seen == ["check-disk", "model-1", "finish"]
  let assert [request] = asked
  assert string.contains(request, "The script could not be run.")
}

pub fn a_turn_that_is_taken_again_runs_no_script_again_test() -> Nil {
  let seen = process.new_subject()
  let fake =
    fake_sandbox.start(in: launcher.Running, seen:, answer: fn(_) {
      Now(printed("disk is full", exit_code: 2))
    })
  let send =
    personal_script.hub(
      seen,
      model: fn(_) { personal_script.says("Done") },
      renew: fn() { personal_script.renewed },
    )
  let take = fn() {
    turn.run_with(
      send,
      fn(_) { fake.launcher },
      scripted(),
      model_pause_ms: 0,
      stop_limit_ms: 5000,
      steer_policy: agent_loop.skip_batches,
      draining: fn() { False },
    )
  }
  assert take() == turn.Answered
  assert personal_script.received(seen) == ["check-disk", "model-1", "finish"]
  assert take() == turn.Answered
  assert !list.contains(personal_script.received(seen), "check-disk")
}

/// The script is a command of the turn like any other: the hub hears of the
/// stop only when it runs no more.
pub fn a_stop_ends_the_script_before_the_hub_hears_of_it_test() -> Nil {
  let seen = process.new_subject()
  let fake =
    fake_sandbox.start(in: launcher.Running, seen:, answer: fn(_) { Hang })
  let send =
    personal_script.hub(
      seen,
      model: fn(_) { personal_script.says("Done") },
      renew: personal_script.stopped_while(fake, 1),
    )
  assert turn.run_with(
      send,
      fn(_) { fake.launcher },
      scripted(),
      model_pause_ms: 0,
      stop_limit_ms: 5000,
      steer_policy: agent_loop.skip_batches,
      draining: fn() { False },
    )
    == turn.Stopped
  assert personal_script.received(seen)
    == ["check-disk", "stop", "state", "state", "stopped"]
  assert fake.hanging() == 0
}

pub fn a_turn_without_a_sandbox_tells_the_model_so_test() -> Nil {
  let #(seen, _, asked) =
    ran(
      hub_client.Turn(..scripted(), sandbox: None),
      printed("never", exit_code: 0),
    )
  assert seen == ["model-1", "finish"]
  let assert [request] = asked
  assert string.contains(request, "there is no sandbox")
}

fn printed(text: String, exit_code exit_code: Int) -> fake_sandbox.Outcome {
  Ok(agent_loop.sandbox_output(
    text:,
    exit_code:,
    ending: agent_loop.exited,
    extent: agent_loop.whole,
  ))
}

fn scripted() -> hub_client.Turn {
  hub_client.Turn(
    ..personal_script.claimed,
    script: Some(hub_client.Check(
      "check-disk",
      300,
      precheck: False,
      blocked_prefix: False,
    )),
  )
}

fn run_of(
  outcome: fake_sandbox.Outcome,
) -> #(List(String), String, List(String)) {
  ran(scripted(), outcome)
}

/// What happened, the body of `finish` and the requests to the model.
fn ran(
  claimed: hub_client.Turn,
  outcome: fake_sandbox.Outcome,
) -> #(List(String), String, List(String)) {
  let seen = process.new_subject()
  let bodies = process.new_subject()
  let requests = process.new_subject()
  let fake =
    fake_sandbox.start(in: launcher.Running, seen:, answer: fn(_) {
      Now(outcome)
    })
  let send =
    personal_script.hub(
      seen,
      model: fn(call) {
        process.send(requests, call.body)
        personal_script.says("Done")
      },
      renew: fn() { personal_script.renewed },
    )
  let send = fn(call: Call) {
    case call.key {
      "finish" -> process.send(bodies, call.body)
      _ -> Nil
    }
    send(call)
  }
  assert turn.run_with(
      send,
      fn(_) { fake.launcher },
      claimed,
      model_pause_ms: 0,
      stop_limit_ms: 5000,
      steer_policy: agent_loop.skip_batches,
      draining: fn() { False },
    )
    == turn.Answered
  let assert [finished] = personal_script.received(bodies)
  #(
    personal_script.received(seen),
    finished,
    personal_script.received(requests),
  )
}
