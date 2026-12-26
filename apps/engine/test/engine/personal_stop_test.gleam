//// A person stops a turn of the personal agent. The hub may hear that it is
//// over only when none of its commands runs any more.

import agent_loop
import engine/commands
import engine/fake_hub
import engine/fake_sandbox.{type Fake, Hang, Now}
import engine/hub_client.{type Call}
import engine/launcher.{type Launcher, Launcher}
import engine/personal_script
import engine/sandbox as runtime
import engine/turn
import gleam/erlang/process.{type Subject}
import gleam/json
import gleam/list
import gleam/string

fn sandbox(state: launcher.State, seen: Subject(String)) -> Fake {
  fake_sandbox.start(in: state, seen:, answer: fn(command) {
    case string.starts_with(command, "work") {
      True -> Hang
      False -> fake_sandbox.printed("a\n")
    }
  })
}

fn works(call: Call) -> fake_hub.Reply {
  case call.key {
    "model-1" -> personal_script.bash("work")
    _ -> personal_script.says("text")
  }
}

pub fn a_stop_ends_the_command_before_the_hub_hears_of_it_test() -> Nil {
  let seen = process.new_subject()
  let fake = sandbox(launcher.Running, seen)
  let send =
    personal_script.hub(
      seen,
      model: works,
      renew: personal_script.stopped_while(fake, 1),
    )
  assert personal_script.run(send, fake.launcher) == turn.Stopped
  // The second look finds it stopped.
  assert personal_script.received(seen)
    == ["model-1", "started", "work", "stop", "state", "state", "stopped"]
  assert fake.hanging() == 0
  // No call of a tool is left that could send one more.
  process.sleep(100)
  assert personal_script.received(seen) == []
}

/// Another session of the agent may work in the sandbox.
pub fn a_stop_without_a_command_leaves_the_sandbox_alone_test() -> Nil {
  let during_the_model = {
    let seen = process.new_subject()
    let fake = sandbox(launcher.Running, seen)
    let model = fn(call: Call) {
      case call.key {
        "model-1" -> personal_script.bash("ls")
        _ -> personal_script.for_a_minute()
      }
    }
    let send =
      personal_script.hub(seen, model:, renew: fn() {
        personal_script.turn_stopped
      })
    #(personal_script.run(send, fake.launcher), personal_script.received(seen))
  }
  assert during_the_model
    == #(turn.Stopped, ["model-1", "started", "ls", "model-2", "stopped"])

  let during_the_start = {
    let seen = process.new_subject()
    let fake = sandbox(launcher.Stopped, seen)
    let launcher =
      Launcher(..fake.launcher, start: fn() {
        process.send(seen, "start")
        process.sleep(60_000)
        Ok(Nil)
      })
    let send =
      personal_script.hub(seen, model: works, renew: fn() {
        personal_script.turn_stopped
      })
    #(personal_script.run(send, launcher), personal_script.received(seen))
  }
  assert during_the_start
    == #(turn.Stopped, [
      "model-1", "started", "not running: work", "start", "stopped",
    ])
}

pub fn a_stop_ends_a_background_process_test() -> Nil {
  let seen = process.new_subject()
  let fake = sandbox(launcher.Running, seen)
  let model = fn(call: Call) {
    case call.key {
      "model-1" ->
        personal_script.asks_with("bash", [
          #("command", json.string("serve")),
          #("background", json.bool(True)),
        ])
      _ -> personal_script.for_a_minute()
    }
  }
  let send =
    personal_script.hub(seen, model:, renew: fn() {
      personal_script.turn_stopped
    })
  assert personal_script.run(send, fake.launcher) == turn.Stopped
  let assert ["model-1", "started", _, "model-2", ..after] =
    personal_script.received(seen)
  assert after == ["stop", "state", "state", "stopped"]
}

/// The answer of the launcher was lost, so the command may still run.
pub fn a_stop_ends_a_command_with_an_unknown_outcome_test() -> Nil {
  let seen = process.new_subject()
  let fake =
    fake_sandbox.start(in: launcher.Running, seen:, answer: fn(_) {
      Now(Error(agent_loop.sandbox_unavailable))
    })
  let model = fn(call: Call) {
    case call.key {
      "model-1" -> personal_script.bash("work")
      _ -> personal_script.for_a_minute()
    }
  }
  let send =
    personal_script.hub(seen, model:, renew: fn() {
      personal_script.turn_stopped
    })
  assert personal_script.run(send, fake.launcher) == turn.Stopped
  assert list.contains(personal_script.received(seen), "stop")
}

/// Its engine died, and nobody told the next one whether the command ended.
pub fn a_stop_ends_the_command_of_the_engine_before_test() -> Nil {
  let seen = process.new_subject()
  let fake = sandbox(launcher.Running, seen)
  let kept =
    personal_script.hub(
      seen,
      model: fn(call) {
        case call.key {
          "model-1" -> personal_script.bash("work")
          _ -> personal_script.for_a_minute()
        }
      },
      renew: fn() { personal_script.renewed },
    )
  let killed =
    process.spawn_unlinked(fn() { personal_script.run(kept, fake.launcher) })
  personal_script.wait_for(fake, 1)
  process.kill(killed)

  let stopping = fn(call: Call) {
    case call.key {
      "renew" -> personal_script.turn_stopped
      _ -> kept(call)
    }
  }
  assert personal_script.run(stopping, fake.launcher) == turn.Stopped
  assert personal_script.received(seen)
    == [
      "model-1", "started", "work", "model-2", "stop", "state", "state",
      "stopped",
    ]
  assert fake.hanging() == 0
}

/// The hub refuses even the journal, so nobody knows whether a command runs.
pub fn a_stop_before_the_journal_is_read_ends_a_possible_command_test() -> Nil {
  let seen = process.new_subject()
  let fake = sandbox(launcher.Running, seen)
  let kept =
    personal_script.hub(seen, model: works, renew: fn() {
      personal_script.turn_stopped
    })
  let send = fn(call: Call) {
    case call.key {
      "history" -> personal_script.turn_stopped
      _ -> kept(call)
    }
  }
  assert personal_script.run(send, fake.launcher) == turn.Stopped
  assert personal_script.received(seen) == ["stop", "state", "state", "stopped"]
}

pub fn a_sandbox_that_does_not_stop_leaves_the_turn_unconfirmed_test() -> Nil {
  use broken <- list.each([
    fn(launcher: Launcher) {
      Launcher(..launcher, stop: fn() { Error(launcher.Refused(503)) })
    },
    fn(launcher: Launcher) {
      Launcher(..launcher, state: fn() { Error(launcher.Refused(503)) })
    },
    fn(launcher: Launcher) {
      Launcher(..launcher, state: fn() { Ok(launcher.Running) })
    },
  ])
  let seen = process.new_subject()
  let fake = sandbox(launcher.Running, seen)
  let send =
    personal_script.hub(
      seen,
      model: works,
      renew: personal_script.stopped_while(fake, 1),
    )
  assert personal_script.run_within(send, broken(fake.launcher), 600)
    == turn.Unconfirmed
  assert !list.contains(personal_script.received(seen), "stopped")
}

pub fn stop_and_state_must_reply_before_the_deadline_test() -> Nil {
  let fake = sandbox(launcher.Running, process.new_subject())
  use slow <- list.each(["stop", "state"])
  let seen = process.new_subject()
  let request = fn(name) {
    process.send(seen, name)
    case name == slow {
      True -> process.sleep(500)
      False -> Nil
    }
  }
  let launcher =
    Launcher(
      ..fake.launcher,
      stop: fn() {
        request("stop")
        Ok(Nil)
      },
      state: fn() {
        request("state")
        Ok(launcher.Stopped)
      },
    )
  let done = process.new_subject()
  process.spawn(fn() {
    let door = commands.start(open: 1)
    process.send(done, runtime.silence(launcher, door, 50))
    commands.end(door)
  })
  assert process.receive(done, within: 300) == Ok(Error(runtime.OutOfTime))
  assert list.last(personal_script.received(seen)) == Ok(slow)
}

pub fn a_stop_that_the_launcher_missed_is_repeated_test() -> Nil {
  let seen = process.new_subject()
  let fake = sandbox(launcher.Running, seen)
  let number = fake_hub.counter()
  let launcher =
    Launcher(..fake.launcher, stop: fn() {
      case number() {
        1 -> Error(launcher.Refused(503))
        _ -> fake.launcher.stop()
      }
    })
  let send =
    personal_script.hub(
      seen,
      model: works,
      renew: personal_script.stopped_while(fake, 1),
    )
  assert personal_script.run(send, launcher) == turn.Stopped
  assert fake.hanging() == 0
}

/// Both sessions of one agent work in its one sandbox.
pub fn the_neighbour_of_a_stopped_turn_goes_on_test() -> Nil {
  let seen = process.new_subject()
  let fake = sandbox(launcher.Running, seen)
  let over = process.new_subject()
  let requests = process.new_subject()
  let ends = process.new_subject()

  process.spawn(fn() {
    let neighbour =
      personal_script.hub(
        process.new_subject(),
        model: fn(call) {
          process.send(requests, call.body)
          case call.key {
            "model-1" -> personal_script.bash("work of the neighbour")
            // The other turn is over first.
            "model-2" -> {
              let told = process.new_subject()
              process.send(over, told)
              let assert Ok(Nil) = process.receive(told, within: 5000)
              personal_script.bash("ls")
            }
            _ -> personal_script.says("text")
          }
        },
        renew: fn() { personal_script.renewed },
      )
    process.send(ends, personal_script.run(neighbour, fake.launcher))
  })
  personal_script.wait_for(fake, 1)
  let send =
    personal_script.hub(
      seen,
      model: works,
      renew: personal_script.stopped_while(fake, 2),
    )
  assert personal_script.run(send, fake.launcher) == turn.Stopped
  let assert Ok(told) = process.receive(over, within: 5000)
  process.send(told, Nil)

  assert process.receive(ends, within: 5000) == Ok(turn.Answered)
  let assert [_, second, third] = personal_script.received(requests)
  assert string.contains(second, "the call may have run")
  assert string.contains(third, "[exit code 0]")
  let #(_, after) =
    list.split_while(personal_script.received(seen), fn(event) {
      event != "stopped"
    })
  assert after == ["stopped", "not running: ls", "start", "ls"]
}
