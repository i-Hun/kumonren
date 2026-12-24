import agent_loop
import engine/fake_hub
import engine/fake_sandbox.{Hang, Now}
import engine/hub_client.{type Call}
import engine/launcher
import engine/personal_script
import engine/turn
import gleam/erlang/process
import gleam/json
import gleam/list

pub fn stop_after_a_lost_reply_and_restart_test() -> Nil {
  assert stops_after_restart(Now(Error(agent_loop.sandbox_unavailable())))
}

pub fn stop_after_two_engine_deaths_test() -> Nil {
  assert stops_after_restart(Hang)
}

pub fn stop_after_a_known_result_and_restart_test() -> Nil {
  assert !stops_after_restart(fake_sandbox.printed("done"))
}

/// The next engine learns of the process from the journal.
pub fn stop_after_a_started_process_and_restart_test() -> Nil {
  assert recover(
    personal_script.asks_with("bash", [
      #("command", json.string("serve")),
      #("background", json.bool(True)),
    ]),
    fake_sandbox.printed("1\n"),
    False,
  )
}

pub fn stop_after_tool_crash_and_engine_restart_test() -> Nil {
  assert recover(personal_script.bash("work"), Hang, True)
}

fn stops_after_restart(answer: fake_sandbox.Answer) -> Bool {
  recover(personal_script.bash("work"), answer, False)
}

fn recover(
  asked: fake_hub.Reply,
  answer: fake_sandbox.Answer,
  crash: Bool,
) -> Bool {
  let seen = process.new_subject()
  let recorded = process.new_subject()
  let fake =
    fake_sandbox.start(in: launcher.Running, seen:, answer: fn(_) { answer })
  let kept =
    personal_script.hub(
      seen,
      model: fn(call) {
        case call.key {
          "model-1" -> asked
          _ -> {
            process.send(recorded, Nil)
            personal_script.for_a_minute()
          }
        }
      },
      renew: fn() { personal_script.renewed },
    )
  let port = case crash {
    False -> fake.launcher
    True ->
      launcher.Launcher(..fake.launcher, run: fn(command, seconds) {
        process.spawn_unlinked(fn() { fake.launcher.run(command, seconds) })
        personal_script.wait_for(fake, 1)
        panic as "tool died after dispatch"
      })
  }
  let start = fn() {
    process.spawn_unlinked(fn() { personal_script.run(kept, port) })
  }
  case answer, crash {
    Hang, False -> {
      let first = start()
      personal_script.wait_for(fake, 1)
      process.kill(first)
    }
    Hang, True | Now(_), False | Now(_), True -> Nil
  }
  let engine = start()
  let assert Ok(Nil) = process.receive(recorded, 5000)
  process.kill(engine)
  let stopping = fn(call: Call) {
    case call.key {
      "renew" -> personal_script.turn_stopped
      _ -> kept(call)
    }
  }
  assert personal_script.run(stopping, fake.launcher) == turn.Stopped
  list.contains(personal_script.received(seen), "stop") && fake.hanging() == 0
}
