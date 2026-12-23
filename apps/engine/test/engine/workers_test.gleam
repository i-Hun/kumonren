import engine/config
import engine/fake_hub
import engine/hub_client.{type Call}
import engine/personal_script as personal
import engine/renewal
import engine/workers
import gleam/erlang/process.{type Pid, type Subject}
import gleam/string

// Keep claim replies in the test process. A worker can only learn of an
// expired turn when the hub grants it again, never from its supervisor.
type Attempt {
  Attempt(worker: Pid, key: String, reply: Subject(fake_hub.Reply))
}

fn start(count: Int, serve: hub_client.Send) {
  let claims = process.new_subject()
  let send = fn(call: Call) {
    case fake_hub.action(call) {
      "claim" -> {
        let worker = process.self()
        process.call_forever(claims, Attempt(worker, call.key, _))
      }
      _ -> serve(call)
    }
  }
  let settings = config.Config("http://hub", "secret", False, count)
  let assert Ok(tree) = workers.start(settings, send, fn() { False })
  process.unlink(tree.pid)
  #(tree.pid, claims)
}

fn next(claims: Subject(Attempt)) -> Attempt {
  let assert Ok(attempt) = process.receive(claims, 2500)
  attempt
}

pub fn only_an_unknown_claim_keeps_its_key_test() {
  let #(tree, claims) = start(1, fn(_) { Error(Nil) })
  let first = next(claims)
  process.send(first.reply, Error(Nil))
  let retry = next(claims)
  assert retry.key == first.key
  process.send(retry.reply, Ok(#(503, "{\"error\":\"try_again\"}")))
  let busy = next(claims)
  assert busy.key == first.key
  process.send(busy.reply, Ok(#(204, "")))
  let empty = next(claims)
  assert empty.key != first.key
  process.send(empty.reply, Ok(#(409, "{\"error\":\"turn_finished\"}")))
  assert next(claims).key != empty.key
  renewal.stop(tree)
}

/// The lease committed, but token issuance failed, a proxy timed out and then
/// the body was truncated. Only the original request can recover that lease.
pub fn a_committed_claim_survives_indeterminate_replies_test() {
  let recovered = process.new_subject()
  let #(tree, claims) =
    start(1, fn(call) {
      process.send(recovered, #(call.path, call.token))
      personal.for_a_minute()
    })
  let first = next(claims)
  process.send(first.reply, Ok(#(500, "{\"error\":\"internal\"}")))
  let gateway = next(claims)
  process.send(gateway.reply, Ok(#(504, "Gateway Timeout")))
  let truncated = next(claims)
  process.send(truncated.reply, Ok(#(200, "{\"turn_id\":\"committed\"")))
  let replay = next(claims)
  let keys = [gateway.key, truncated.key, replay.key]
  case replay.key == first.key {
    True -> grant(replay, "committed", "original")
    False -> grant(replay, "different", "new")
  }
  let first_read = process.receive(recovered, 1000)
  renewal.stop(tree)
  assert keys == [first.key, first.key, first.key]
  assert first_read == Ok(#("/internal/v1/turns/committed/history", "original"))
}

fn grant(attempt: Attempt, id: String, token: String) {
  let body =
    "{\"turn_id\":\""
    <> id
    <> "\",\"token\":\""
    <> token
    <> "\",\"claim_seconds\":3,\"model\":\"m\",\"question\":\"task\",\"reports\":[\"a\",\"b\"],\"sandbox\":null}"
  process.send(attempt.reply, Ok(#(200, body)))
}

pub fn a_killed_worker_does_not_restart_its_turn_or_its_sibling_test() {
  let dispatched = process.new_subject()
  let resumed = process.new_subject()
  let finished = process.new_subject()
  let journal = fake_hub.start(fn(_, _) { Error(Nil) })
  let other = fake_hub.start(fn(_, _) { Error(Nil) })
  let send = fn(call: Call) {
    case fake_hub.action(call), call.token {
      "renew", _ -> personal.renewed
      "model-calls", "old" -> personal.asks("atlas.read", [#("report", "a")])
      "tool-calls", _ -> {
        process.send(dispatched, call.token)
        personal.for_a_minute()
      }
      "model-calls", "new" -> {
        process.send(resumed, call)
        personal.for_a_minute()
      }
      "model-calls", "sibling" -> personal.says("unverified")
      "fail", "sibling" -> {
        process.send(finished, call.token)
        Ok(#(200, "{}"))
      }
      _, "sibling" -> other.send(call)
      _, _ -> journal.send(call)
    }
  }
  let #(tree, claims) = start(2, send)
  let first = next(claims)
  let sibling = next(claims)
  grant(first, "a", "old")
  assert process.receive(dispatched, 2000) == Ok("old")
  process.kill(first.worker)
  let replacement = next(claims)
  assert replacement.key != first.key
  assert replacement.worker != first.worker
  grant(sibling, "b", "sibling")
  assert process.receive(finished, 2000) == Ok("sibling")
  assert next(claims).worker == sibling.worker
  // The old grant has a three-second lease. No local replay while it lives.
  assert process.receive(dispatched, 3000) == Error(Nil)
  grant(replacement, "a", "new")
  let assert Ok(request) = process.receive(resumed, 2000)
  assert request.key == "model-2"
  assert string.contains(request.body, "tool_call_id")
  assert process.receive(dispatched, 0) == Error(Nil)
  renewal.stop(tree)
  process.kill(journal.pid)
  process.kill(other.pid)
}

pub fn repeatedly_killed_workers_exhaust_the_supervisor_test() {
  let #(tree, claims) = start(1, fn(_) { Error(Nil) })
  let monitor = process.monitor(tree)
  process.kill(next(claims).worker)
  process.kill(next(claims).worker)
  process.kill(next(claims).worker)
  let down =
    process.new_selector()
    |> process.select_specific_monitor(monitor, fn(down) { down.reason })
    |> process.selector_receive(2000)
  let assert Ok(process.Abnormal(_)) = down
}
