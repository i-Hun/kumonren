import agent_loop
import engine/config
import engine/fake_hub
import engine/hub_client.{type Call}
import engine/idle_workers
import engine/personal_script as personal
import engine/renewal
import engine/signals
import engine/workers
import gleam/erlang/process.{type Pid, type Subject}
import gleam/list
import gleam/option
import gleam/string

// Keep claim replies in the test process. A worker can only learn of an
// expired turn when the hub grants it again, never from its supervisor.
type Attempt {
  Attempt(
    worker: Pid,
    key: String,
    body: String,
    reply: Subject(fake_hub.Reply),
  )
}

fn start(count: Int, serve: hub_client.Send) -> #(Pid, Subject(Attempt)) {
  let line = process.new_name("line")
  start_until(count, serve, fn() { False }, option.None, line)
}

fn start_until(
  count: Int,
  serve: hub_client.Send,
  draining: fn() -> Bool,
  wait: option.Option(signals.Wait),
  line: process.Name(idle_workers.Message),
) -> #(Pid, Subject(Attempt)) {
  let claims = process.new_subject()
  let send = fn(call: Call) {
    case fake_hub.action(call) {
      "claim" -> {
        let worker = process.self()
        process.call_forever(claims, Attempt(worker, call.key, call.body, _))
      }
      _ -> serve(call)
    }
  }
  let settings =
    config.Config(
      "http://hub",
      "secret",
      agent_loop.skip_batches,
      count,
      0,
      option.None,
      "127.0.0.1",
    )
  let assert Ok(tree) =
    workers.start_with_line(
      settings,
      send,
      draining,
      fn(_) { Nil },
      line,
      wait:,
    )
  process.unlink(tree.pid)
  #(tree.pid, claims)
}

fn next(claims: Subject(Attempt)) -> Attempt {
  let assert Ok(attempt) = process.receive(claims, 2500)
  attempt
}

pub fn terminal_refusals_rotate_the_key_test() -> Nil {
  let #(tree, claims) = start(1, fn(_) { fake_hub.no_reply })
  let first = next(claims)
  process.send(first.reply, fake_hub.no_reply)
  let retry = next(claims)
  process.send(retry.reply, Ok(#(503, "{\"error\":\"try_again\"}")))
  let busy = next(claims)
  process.send(busy.reply, Ok(#(409, "{\"error\":\"turn_finished\"}")))
  let fresh = next(claims)
  renewal.stop(tree)
  assert retry.key == first.key
  assert busy.key == first.key
  assert fresh.key != first.key
}

pub fn empty_retries_can_overtake_a_claim_before_it_acquires_a_turn_test() -> Nil {
  let reads = process.new_subject()
  let #(tree, claims) =
    start(1, fn(call) {
      process.send(reads, #(call.path, call.token))
      Ok(#(409, "{\"error\":\"claim_lost\"}"))
    })
  let original = next(claims)
  // The proxy times out while the original request is still queued at the hub.
  let queued = process.new_subject()
  let acquired = process.new_subject()
  process.spawn(fn() {
    let eligible = process.new_subject()
    process.send(queued, eligible)
    let turn = process.receive_forever(eligible)
    process.send(acquired, #(original.key, turn))
  })
  let assert Ok(eligible) = process.receive(queued, 1000)
  process.send(original.reply, Ok(#(504, "Gateway Timeout")))
  let empty = next(claims)
  process.send(empty.reply, Ok(#(204, "")))
  let busy = next(claims)
  process.send(busy.reply, Ok(#(204, "")))

  // The sandbox becomes free. Only a replay of the delayed request gets it.
  process.send(eligible, "delayed")
  let assert Ok(#(owner, turn)) = process.receive(acquired, 1000)
  let replay = next(claims)
  case replay.key == owner {
    True -> grant(replay, turn, "original")
    False -> grant(replay, "different", "new")
  }
  let read = process.receive(reads, 1000)
  let fresh = next(claims)
  renewal.stop(tree)
  assert read == Ok(#("/internal/v1/turns/delayed/history", "original"))
  assert [empty.key, busy.key, replay.key] == [owner, owner, owner]
  assert fresh.key != owner
}

/// The lease committed, but token issuance failed, a proxy timed out and then
/// the body was truncated. Only the original request can recover that lease.
pub fn a_committed_claim_survives_indeterminate_replies_test() -> Nil {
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

fn grant(attempt: Attempt, id: String, token: String) -> Nil {
  let body =
    "{\"turn_id\":\""
    <> id
    <> "\",\"token\":\""
    <> token
    <> "\",\"claim_seconds\":3,\"model\":\"m\",\"question\":\"task\",\"reports\":[\"a\",\"b\"],\"tools\":[],\"sandbox\":null,\"model_profile\":\"guided\"}"
  process.send(attempt.reply, Ok(#(200, body)))
}

/// Even without a wake, the idle head polls again with a fresh key.
pub fn one_idle_worker_asks_for_the_whole_engine_test() -> Nil {
  let #(tree, claims) = start(4, fn(_) { fake_hub.no_reply })
  let first = next(claims)
  assert process.receive(claims, 300) == Error(Nil)
  process.send(first.reply, Ok(#(204, "")))
  assert process.receive(claims, 4000) == Error(Nil)
  let assert Ok(again) = process.receive(claims, 2500)
  assert again.worker == first.worker
  assert again.key != first.key
  // An unknown outcome belongs to the worker whose key it is.
  process.send(again.reply, fake_hub.no_reply)
  let retry = next(claims)
  assert #(retry.worker, retry.key) == #(again.worker, again.key)
  assert process.receive(claims, 300) == Error(Nil)
  renewal.stop(tree)
}

pub fn a_full_queue_fills_all_workers_without_a_pause_test() -> Nil {
  let #(tree, claims) = start(3, fn(_) { personal.for_a_minute() })
  let first = next(claims)
  // An idle worker pauses only after an answer without a turn.
  assert process.receive(claims, 300) == Error(Nil)
  grant(first, "a", "a")
  let assert Ok(second) = process.receive(claims, 900)
  grant(second, "b", "b")
  let assert Ok(third) = process.receive(claims, 900)
  grant(third, "c", "c")
  assert process.receive(claims, 300) == Error(Nil)
  renewal.stop(tree)
  let workers = [first.worker, second.worker, third.worker]
  assert list.unique(workers) == workers
}

/// Automated turns may take hours, so they never get the last quarter.
pub fn the_last_idle_workers_ask_only_for_turns_of_people_test() -> Nil {
  let short = process.new_subject()
  let #(tree, claims) =
    start(5, fn(call) {
      case call.token {
        "short" -> process.call_forever(short, fn(reply) { reply })
        _ -> personal.for_a_minute()
      }
    })
  let any = "{\"people_only\":false}"
  let people = "{\"people_only\":true}"
  let taken = fn(id) {
    let attempt = next(claims)
    grant(attempt, id, id)
    attempt.body
  }
  assert list.map(["a", "b", "c", "short"], taken) == [any, any, any, any]
  let last = next(claims)
  process.send(last.reply, Ok(#(204, "")))
  assert process.receive(claims, 300) == Error(Nil)
  // A second worker is idle again, and the first hears of it at once.
  let assert Ok(ends) = process.receive(short, 1000)
  process.send(ends, Ok(#(409, "{\"error\":\"claim_lost\"}")))
  let again = next(claims)
  assert [last.body, again.body] == [people, any]
  renewal.stop(tree)

  let #(tree, claims) = start(2, fn(_) { personal.for_a_minute() })
  let first = next(claims)
  grant(first, "a", "a")
  let second = next(claims)
  renewal.stop(tree)
  assert [first.body, second.body] == [any, people]

  let #(tree, claims) = start(1, fn(_) { personal.for_a_minute() })
  let only = next(claims)
  renewal.stop(tree)
  assert only.body == any
}

pub fn a_dead_worker_does_not_hold_up_the_others_test() -> Nil {
  let #(tree, claims) = start(2, fn(_) { fake_hub.no_reply })
  let first = next(claims)
  process.kill(first.worker)
  let second = next(claims)
  assert second.worker != first.worker
  assert second.key != first.key
  assert process.receive(claims, 300) == Error(Nil)
  renewal.stop(tree)
}

pub fn waiting_workers_end_when_the_engine_drains_test() -> Nil {
  let gate = process.new_name("test_admission")
  let assert Ok(Nil) = process.register(process.self(), gate)
  let polling = process.new_subject()
  let wait = fn(_) {
    process.send(polling, process.self())
    personal.for_a_minute()
  }
  let draining = fn() { process.named(gate) == Error(Nil) }
  let #(tree, claims) =
    start_until(
      3,
      fn(_) { fake_hub.no_reply },
      draining,
      option.Some(wait),
      process.new_name("line"),
    )
  let assert Ok(listener) = process.receive(polling, 1000)
  let monitor = process.monitor(tree)
  let first = next(claims)
  assert process.receive(claims, 300) == Error(Nil)
  let assert Ok(Nil) = process.unregister(gate)
  process.send(first.reply, Ok(#(204, "")))
  let down =
    process.new_selector()
    |> process.select_specific_monitor(monitor, fn(_) { Nil })
    |> process.selector_receive(2500)
  assert down == Ok(Nil)
  assert !process.is_alive(listener)
  assert process.receive(claims, 0) == Error(Nil)
}

pub fn a_killed_worker_does_not_restart_its_turn_or_its_sibling_test() -> Nil {
  let dispatched = process.new_subject()
  let resumed = process.new_subject()
  let finished = process.new_subject()
  let journal = fake_hub.start(fn(_, _) { fake_hub.no_reply })
  let other = fake_hub.start(fn(_, _) { fake_hub.no_reply })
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
  grant(first, "a", "old")
  let sibling = next(claims)
  assert process.receive(dispatched, 2000) == Ok("old")
  process.kill(first.worker)
  grant(sibling, "b", "sibling")
  let replacement = next(claims)
  assert replacement.key != first.key
  assert replacement.worker != first.worker
  assert replacement.worker != sibling.worker
  assert process.receive(finished, 2000) == Ok("sibling")
  // The old grant has a three-second lease. No local replay while it lives.
  assert process.receive(dispatched, 3000) == Error(Nil)
  grant(replacement, "a", "new")
  let assert Ok(request) = process.receive(resumed, 2000)
  assert request.key == "model-2"
  assert string.contains(request.body, "tool_call_id")
  assert process.receive(dispatched, 0) == Error(Nil)
  assert next(claims).worker == sibling.worker
  renewal.stop(tree)
  process.kill(journal.pid)
  process.kill(other.pid)
}

pub fn repeatedly_killed_workers_exhaust_the_supervisor_test() -> Nil {
  let #(tree, claims) = start(1, fn(_) { fake_hub.no_reply })
  let monitor = process.monitor(tree)
  process.kill(next(claims).worker)
  process.kill(next(claims).worker)
  process.kill(next(claims).worker)
  let down =
    process.new_selector()
    |> process.select_specific_monitor(monitor, fn(down) { down.reason })
    |> process.selector_receive(2000)
  let assert Ok(process.Abnormal(_)) = down
  Nil
}

/// A line restart must not give an unresolved request a second head.
pub fn the_death_of_the_line_does_not_end_the_engine_test() -> Nil {
  let line = process.new_name("test_line")
  let serve = fn(_) { fake_hub.no_reply }
  let #(tree, claims) = start_until(8, serve, fn() { False }, option.None, line)
  let first = next(claims)
  let assert Ok(pid) = process.named(line)
  process.kill(pid)
  process.send(first.reply, fake_hub.no_reply)
  let again = next(claims)
  assert #(again.worker, again.key) == #(first.worker, first.key)
  assert process.receive(claims, 300) == Error(Nil)
  grant(again, "a", "a")
  assert next(claims).worker != first.worker
  renewal.stop(tree)
}

pub fn a_restarted_line_keeps_the_last_worker_for_people_test() -> Nil {
  let short = process.new_subject()
  let serve = fn(call: Call) {
    case call.token {
      "short" -> process.call_forever(short, fn(reply) { reply })
      _ -> personal.for_a_minute()
    }
  }
  let line = process.new_name("test_line")
  let #(tree, claims) = start_until(4, serve, fn() { False }, option.None, line)
  list.each(["a", "b", "short"], fn(id) { grant(next(claims), id, id) })
  let assert Ok(ends) = process.receive(short, 1000)
  let last = next(claims)
  let assert Ok(pid) = process.named(line)
  process.kill(pid)
  process.send(last.reply, fake_hub.no_reply)
  let retry = next(claims)
  assert #(retry.worker, retry.key) == #(last.worker, last.key)
  assert retry.body == "{\"people_only\":true}"
  process.send(retry.reply, Ok(#(204, "")))
  process.send(ends, Ok(#(409, "{\"error\":\"claim_lost\"}")))
  let assert Ok(woken) = process.receive(claims, 750)
  assert woken.worker == last.worker
  assert woken.body == "{\"people_only\":false}"
  assert process.receive(claims, 200) == Error(Nil)
  renewal.stop(tree)
}
