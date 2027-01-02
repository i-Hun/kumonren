//// The files of a kept sandbox are saved before a call may change them.

import agent_checkpoints
import agent_loop
import engine/checkpoint
import engine/commands
import engine/fake_sandbox
import engine/hub_client
import engine/launcher.{type Launcher, Launcher}
import engine/personal_script
import engine/turn
import ffi
import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string

/// Tells every command to `seen`. `take` answers the command of a checkpoint.
fn sandbox(
  seen: Subject(String),
  take take: Result(agent_loop.SandboxOutput, agent_loop.SandboxFailure),
) -> Launcher {
  Launcher(
    start: fn() { Ok(Nil) },
    run: fn(command, _) {
      let command = fake_sandbox.own_text(command)
      case command == agent_checkpoints.take("t1") {
        True -> {
          process.send(seen, "take")
          take
        }
        False -> {
          case string.contains(command, "tail -n") {
            True -> process.send(seen, "read")
            False ->
              case string.contains(command, "printf %s") {
                True -> process.send(seen, "write")
                False -> Nil
              }
          }
          case command {
            "a-script" | "a-goal-check" -> process.send(seen, command)
            _ -> Nil
          }
          printed(0)
        }
      }
    },
    keyed: fn(_, _, _) { panic as "unexpected keyed command" },
    resume_keyed: fn(_) { panic as "unexpected keyed resume" },
    stop: fn() { Ok(Nil) },
    state: fn() { Ok(launcher.Running) },
  )
}

fn printed(
  exit_code: Int,
) -> Result(agent_loop.SandboxOutput, agent_loop.SandboxFailure) {
  Ok(agent_loop.sandbox_output(
    text: "",
    exit_code:,
    ending: agent_loop.exited,
    extent: agent_loop.whole,
  ))
}

/// The model reads a file, writes it twice and answers.
fn sent(
  home: hub_client.Home,
  take: Result(agent_loop.SandboxOutput, agent_loop.SandboxFailure),
) -> List(String) {
  let seen = process.new_subject()
  let hub = process.new_subject()
  let write = [#("path", "a"), #("content", "x")]
  let send =
    personal_script.hub(
      hub,
      model: fn(call) {
        case call.key {
          "model-1" -> personal_script.asks("read", [#("path", "a")])
          "model-2" | "model-3" -> personal_script.asks("write", write)
          _ -> personal_script.says("done")
        }
      },
      renew: fn() { personal_script.renewed },
    )
  let claimed =
    hub_client.Turn(
      ..personal_script.claimed,
      sandbox: Some(hub_client.Sandbox("http://launcher", "local", "key", home)),
    )
  assert personal_script.run_turn(send, sandbox(seen, take), claimed)
    == turn.Answered
  fake_sandbox.received(seen) |> list.filter(fn(command) { command != "" })
}

/// The second change comes soon after the first, so it does not even ask.
pub fn a_checkpoint_is_taken_before_a_change_and_not_before_a_read_test() -> Nil {
  assert sent(hub_client.Kept, printed(0)) == ["read", "take", "write", "write"]
}

/// The disk of a card stays until the card is closed.
pub fn the_disk_of_a_card_gets_checkpoints_too_test() -> Nil {
  assert sent(hub_client.TaskDisk, printed(0))
    == ["read", "take", "write", "write"]
}

pub fn work_that_goes_on_gets_a_checkpoint_again_test() -> Nil {
  let asked = process.new_subject()
  let door = commands.start(open: 0)
  let claimed =
    hub_client.Turn(
      ..personal_script.claimed,
      sandbox: Some(hub_client.Sandbox(
        "http://launcher",
        "local",
        "key",
        hub_client.Kept,
      )),
    )
  let change = fn() {
    checkpoint.of_turn(claimed, door, fn(command, _) {
      process.send(asked, command)
      printed(0)
    })
  }
  let ago = fn(minutes) {
    commands.saved(door, at: ffi.monotonic_ms() - minutes * 60_000)
  }
  change()
  change()
  ago(9)
  change()
  let take = agent_checkpoints.take("t1")
  assert fake_sandbox.received(asked) == [take]
  ago(10)
  change()
  change()
  assert fake_sandbox.received(asked) == [take]
  commands.end(door)
}

pub fn a_sandbox_of_one_turn_gets_no_checkpoint_test() -> Nil {
  assert sent(hub_client.OneTurn, printed(0)) == ["read", "write", "write"]
  assert sent(hub_client.MainBusy, printed(0)) == ["read", "write", "write"]
}

pub fn a_checkpoint_that_fails_does_not_stop_the_call_test() -> Nil {
  assert sent(hub_client.Kept, printed(agent_checkpoints.too_large))
    == ["read", "take", "write", "write"]
  // Without an answer nobody knows whether there is one, so the next call asks.
  assert sent(hub_client.Kept, Error(agent_loop.sandbox_unavailable))
    == ["read", "take", "write", "take", "write"]
}

/// Both are commands that the model does not call, and both may change files.
pub fn a_checkpoint_is_taken_before_a_script_and_a_goal_check_test() -> Nil {
  assert outside_the_model(
      Some(hub_client.Check(
        "a-script",
        5,
        precheck: False,
        blocked_prefix: False,
      )),
      None,
    )
    == ["take", "a-script"]
  assert outside_the_model(
      None,
      Some(hub_client.Check(
        "a-goal-check",
        5,
        precheck: False,
        blocked_prefix: False,
      )),
    )
    == ["take", "a-goal-check"]
}

fn outside_the_model(
  script: Option(hub_client.Check),
  check: Option(hub_client.Check),
) -> List(String) {
  let seen = process.new_subject()
  let send =
    personal_script.hub(
      process.new_subject(),
      model: fn(_) { personal_script.says("done") },
      renew: fn() { personal_script.renewed },
    )
  let claimed =
    hub_client.Turn(
      ..personal_script.claimed,
      sandbox: Some(hub_client.Sandbox(
        "http://launcher",
        "local",
        "key",
        hub_client.Kept,
      )),
      script:,
      check:,
    )
  assert personal_script.run_turn(send, sandbox(seen, printed(0)), claimed)
    == turn.Answered
  fake_sandbox.received(seen) |> list.filter(fn(command) { command != "" })
}
