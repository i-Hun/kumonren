import agent_loop
import engine/fake_sandbox.{Hang, Now}
import engine/hub_client.{type Call}
import engine/launcher
import engine/personal_script.{
  bash, for_a_minute, hub, received, renewed, run, turn_stopped, wait_for,
}
import engine/turn
import gleam/erlang/process
import gleam/list

pub fn stop_after_a_lost_reply_and_restart_test() {
  assert stops_after_restart(Now(Error(agent_loop.sandbox_unavailable())))
}

pub fn stop_after_two_engine_deaths_test() {
  assert stops_after_restart(Hang)
}

pub fn stop_after_a_known_result_and_restart_test() {
  assert !stops_after_restart(fake_sandbox.printed("done"))
}

fn stops_after_restart(answer: fake_sandbox.Answer) -> Bool {
  let seen = process.new_subject()
  let recorded = process.new_subject()
  let fake =
    fake_sandbox.start(in: launcher.Running, seen:, answer: fn(_) { answer })
  let kept =
    hub(
      seen,
      model: fn(call) {
        case call.key {
          "model-1" -> bash("work")
          _ -> {
            process.send(recorded, Nil)
            for_a_minute()
          }
        }
      },
      renew: fn() { renewed },
    )
  let start = fn() { process.spawn_unlinked(fn() { run(kept, fake.launcher) }) }
  case answer {
    Hang -> {
      let first = start()
      wait_for(fake, 1)
      process.kill(first)
    }
    Now(_) -> Nil
  }
  let engine = start()
  let assert Ok(Nil) = process.receive(recorded, 5000)
  process.kill(engine)
  let stopping = fn(call: Call) {
    case call.key {
      "renew" -> turn_stopped
      _ -> kept(call)
    }
  }
  assert run(stopping, fake.launcher) == turn.Stopped
  list.contains(received(seen), "stop")
}
