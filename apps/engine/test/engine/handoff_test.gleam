import agent_loop
import engine/fake_hub
import engine/hub_client.{type Call}
import engine/personal_script as personal
import engine/turn
import gleam/erlang/process
import gleam/list
import gleam/option.{None}
import gleam/string

pub fn a_paid_reply_is_saved_without_starting_its_tool_test() -> Nil {
  let gate = process.new_name("handoff")
  let assert Ok(Nil) = process.register(process.self(), gate)
  let hub =
    fake_hub.start(fn(action, _) {
      case action {
        "model-calls" -> {
          let assert Ok(Nil) = process.unregister(gate)
          personal.bash("change")
        }
        "release" -> Ok(#(200, "{}"))
        _ -> fake_hub.no_reply
      }
    })
  let end =
    turn.run(
      hub.send,
      personal.claimed,
      0,
      steer_policy: agent_loop.finish_batches,
      draining: fn() { process.named(gate) == Error(Nil) },
      launcher_wait_ms: 0,
      stops: None,
    )
  assert end == turn.Handoff
  let assert [release, recorded, model, ..] = list.reverse(hub.calls())
  assert release.key == "release"
  assert fake_hub.action(recorded) == "events"
  assert string.contains(recorded.body, "change")
  assert model.key == "model-1"
  process.kill(hub.pid)
}

pub fn stop_wins_even_when_a_claim_arrives_after_shutdown_test() -> Nil {
  let calls = process.new_subject()
  let send = fn(call: Call) {
    process.send(calls, call.key)
    case call.key {
      "release" -> personal.turn_stopped
      "stopped" -> Ok(#(200, "{}"))
      _ -> fake_hub.no_reply
    }
  }
  let claimed = hub_client.Turn(..personal.claimed, reports: ["a", "b"])
  assert turn.run(
      send,
      claimed,
      0,
      steer_policy: agent_loop.skip_batches,
      draining: fn() { True },
      launcher_wait_ms: 0,
      stops: None,
    )
    == turn.Stopped
  assert personal.received(calls) == ["release", "stopped"]
}

pub fn handoff_waits_for_a_renewal_already_on_the_wire_test() -> Nil {
  let gate = process.new_name("handoff")
  let assert Ok(Nil) = process.register(process.self(), gate)
  let model = process.new_subject()
  let renewal = process.new_subject()
  let saved = process.new_subject()
  let release = process.new_subject()
  let finished = process.new_subject()
  let hub = fake_hub.start(fn(_, _) { fake_hub.no_reply })
  let send = fn(call: Call) {
    case fake_hub.action(call) {
      "model-calls" -> process.call_forever(model, fn(reply) { reply })
      "renew" -> process.call_forever(renewal, fn(reply) { reply })
      "release" -> {
        process.send(release, call.token)
        Ok(#(200, "{}"))
      }
      _ -> {
        let result = hub.send(call)
        case call.key {
          "journal-2" -> process.send(saved, Nil)
          _ -> Nil
        }
        result
      }
    }
  }
  process.spawn(fn() {
    let end =
      turn.run(
        send,
        personal.claimed,
        0,
        steer_policy: agent_loop.skip_batches,
        draining: fn() { process.named(gate) == Error(Nil) },
        launcher_wait_ms: 0,
        stops: None,
      )
    process.send(finished, end)
  })
  let assert Ok(answer) = process.receive(model, 1000)
  let assert Ok(extend) = process.receive(renewal, 2000)
  let assert Ok(Nil) = process.unregister(gate)
  process.send(answer, personal.bash("work"))
  assert process.receive(saved, 1000) == Ok(Nil)
  assert process.receive(release, 100) == Error(Nil)
  process.send(extend, personal.renewed)
  assert process.receive(release, 1000) == Ok(personal.claimed.token)
  assert process.receive(finished, 1000) == Ok(turn.Handoff)
  process.kill(hub.pid)
}
