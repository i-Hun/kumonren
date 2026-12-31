//// Hold the hub's replies so a signal can overtake an empty claim or a renewal.

import agent_loop
import engine/config
import engine/fake_hub
import engine/hub_client.{type Call}
import engine/observe
import engine/personal_script as personal
import engine/renewal
import engine/signals
import engine/workers
import gleam/bit_array
import gleam/bytes_tree
import gleam/erlang/process.{type Pid, type Subject}
import gleam/http
import gleam/http/request
import gleam/http/response
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import mist

type Request {
  Request(by: Pid, call: Call, reply: Subject(fake_hub.Reply))
}

type Poll {
  Poll(body: String, reply: Subject(fake_hub.Reply))
}

type Engine {
  Engine(
    tree: Pid,
    polls: Subject(Poll),
    claims: Subject(Request),
    turns: Subject(Request),
    events: Subject(observe.Event),
  )
}

fn start(workers: Int) -> Engine {
  let polls = process.new_subject()
  let claims = process.new_subject()
  let turns = process.new_subject()
  let events = process.new_subject()
  let wait = fn(body) { process.call_forever(polls, Poll(body, _)) }
  let send = fn(call: Call) {
    case fake_hub.action(call) {
      "claim" -> process.call_forever(claims, Request(process.self(), call, _))
      _ -> process.call_forever(turns, Request(process.self(), call, _))
    }
  }
  let config =
    config.Config(
      "http://hub",
      "engine-token",
      agent_loop.skip_batches,
      workers,
      0,
      None,
      "127.0.0.1",
    )
  let assert Ok(tree) =
    workers.start(
      config,
      send,
      fn() { False },
      process.send(events, _),
      wait: Some(wait),
    )
  process.unlink(tree.pid)
  Engine(tree.pid, polls, claims, turns, events)
}

fn next(inbox: Subject(a)) -> a {
  let assert Ok(message) = process.receive(inbox, 750)
  message
}

fn cursors(work: String, stop: String) -> String {
  json.object([#("work", json.string(work)), #("stop", json.string(stop))])
  |> json.to_string
}

const empty = Ok(#(204, ""))

pub fn the_wait_uses_the_engine_bearer_and_only_cursors_test() -> Nil {
  let requests = process.new_subject()
  let port = process.new_subject()
  let body = cursors("a", "b")
  let handler = fn(request: request.Request(mist.Connection)) {
    let assert Ok(read) = mist.read_body(request, 1000)
    process.send(requests, #(
      read.method,
      read.path,
      request.get_header(read, "authorization"),
      request.get_header(read, "content-type"),
      bit_array.to_string(read.body),
    ))
    response.new(200)
    |> response.set_body(mist.Bytes(bytes_tree.from_string(body)))
  }
  let assert Ok(server) =
    mist.new(handler)
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.after_start(fn(number, _, _) { process.send(port, number) })
    |> mist.start
  let assert Ok(number) = process.receive(port, 5000)
  let wait =
    signals.http("http://127.0.0.1:" <> int.to_string(number), "engine")
  let sent = cursors("", "")
  let reply = wait(sent)
  process.send_exit(server.pid)
  assert reply == Ok(#(200, body))
  assert next(requests)
    == #(
      http.Post,
      "/internal/v1/turns/signals",
      Ok("Bearer engine"),
      Ok("application/json"),
      Ok(sent),
    )
}

pub fn work_does_not_retire_an_ambiguous_claim_key_test() -> Nil {
  let engine = start(2)
  let claim = next(engine.claims)
  process.send(claim.reply, fake_hub.no_reply)
  let assert Ok(retry) = process.receive(engine.claims, 2000)
  assert retry.call.key == claim.call.key
  process.send(retry.reply, empty)
  process.send(next(engine.polls).reply, Ok(#(200, cursors("w", "s"))))
  let woken = next(engine.claims)
  assert woken.by == claim.by
  assert woken.call.key == claim.call.key
  renewal.stop(engine.tree)
}

/// The journal read stays in flight until the lease is lost or the turn stops.
fn grant(engine: Engine, token: String, seconds: Int) -> Pid {
  let claim = next(engine.claims)
  let turn =
    "{\"turn_id\":\""
    <> token
    <> "\",\"token\":\""
    <> token
    <> "\",\"claim_seconds\":"
    <> int.to_string(seconds)
    <> ",\"model\":\"m\",\"question\":\"task\",\"reports\":[\"a\",\"b\"],\"tools\":[],\"sandbox\":null,\"model_profile\":\"guided\"}"
  process.send(claim.reply, Ok(#(200, turn)))
  let reading = next(engine.turns)
  assert fake_hub.action(reading.call) == "history"
  reading.by
}

pub fn only_a_renewal_can_confirm_which_turn_to_stop_test() -> Nil {
  let engine = start(2)
  let a = grant(engine, "a", 60)
  let b = grant(engine, "b", 60)
  process.send(next(engine.polls).reply, Ok(#(200, cursors("1", "one"))))
  let poll = next(engine.polls)
  let checks = [next(engine.turns), next(engine.turns)]
  assert list.sort(list.map(checks, fn(r) { r.call.token }), string.compare)
    == ["a", "b"]
  assert process.is_alive(a) && process.is_alive(b)
  assert process.receive(engine.claims, 100) == Error(Nil)
  list.each(checks, fn(check) {
    assert fake_hub.action(check.call) == "renew"
    let reply = case check.call.token {
      "a" -> personal.turn_stopped
      _ -> personal.renewed
    }
    process.send(check.reply, reply)
  })
  let stopped = next(engine.turns)
  assert fake_hub.action(stopped.call) == "stopped"
  assert stopped.call.token == "a"
  assert !process.is_alive(a) && process.is_alive(b)
  // A work change alone must not check the surviving turn.
  process.send(poll.reply, Ok(#(200, cursors("2", "one"))))
  let poll = next(engine.polls)
  assert process.receive(engine.turns, 100) == Error(Nil)
  process.send(poll.reply, Ok(#(200, cursors("2", "two"))))
  let check = next(engine.turns)
  assert fake_hub.action(check.call) == "renew"
  assert check.call.token == "b"
  assert process.is_alive(b)
  renewal.stop(engine.tree)
}

/// A stop can be committed after the hub accepted a renewal but before this
/// engine received its reply. One new check covers all such notifications.
pub fn a_burst_during_a_renewal_needs_one_more_check_test() -> Nil {
  let engine = start(1)
  let working = grant(engine, "t", 60)
  process.send(next(engine.polls).reply, Ok(#(200, cursors("w", "one"))))
  let first = next(engine.turns)
  assert fake_hub.action(first.call) == "renew"
  process.send(next(engine.polls).reply, Ok(#(200, cursors("w", "two"))))
  process.send(next(engine.polls).reply, Ok(#(200, cursors("w", "three"))))
  let _ = next(engine.polls)
  assert process.receive(engine.turns, 100) == Error(Nil)
  process.send(first.reply, personal.renewed)
  let second = next(engine.turns)
  assert fake_hub.action(second.call) == "renew"
  process.send(second.reply, personal.renewed)
  assert process.receive(engine.turns, 200) == Error(Nil)
  assert process.is_alive(working)
  renewal.stop(engine.tree)
}

/// An early check succeeds, then a real Stop loses its hint. The original
/// two-second renewal still has to see it, not two seconds from the check.
pub fn an_early_check_does_not_defer_the_scheduled_renewal_test() -> Nil {
  let engine = start(1)
  let working = grant(engine, "t", 6)
  assert process.receive(engine.turns, 1000) == Error(Nil)
  process.send(next(engine.polls).reply, Ok(#(200, cursors("w", "s"))))
  let early = next(engine.turns)
  assert fake_hub.action(early.call) == "renew"
  process.send(early.reply, personal.renewed)
  // A reset would take another 2000 ms. Keep the deadline below that.
  let assert Ok(scheduled) = process.receive(engine.turns, 1600)
  assert fake_hub.action(scheduled.call) == "renew"
  process.send(scheduled.reply, personal.turn_stopped)
  assert fake_hub.action(next(engine.turns).call) == "stopped"
  assert !process.is_alive(working)
  renewal.stop(engine.tree)
}

/// A hub without this route must not face a busy retry loop. A dropped hint
/// also cannot strand the head when the hub starts assigning work again.
pub fn a_missing_signals_route_leaves_claims_live_test() -> Nil {
  let engine = start(2)
  let first = next(engine.claims)
  let poll = next(engine.polls)
  process.send(first.reply, empty)
  process.send(poll.reply, Ok(#(404, "{}")))
  assert next(engine.events) == observe.HubAnswered
  assert process.receive(engine.polls, 1500) == Error(Nil)
  let assert Ok(fallback) = process.receive(engine.claims, 10_000)
  assert fallback.by == first.by
  assert fallback.call.key != first.call.key
  let assert Ok(retry) = process.receive(engine.polls, 10_000)
  assert retry.body == poll.body
  assert process.receive(engine.events, 0) == Error(Nil)
  renewal.stop(engine.tree)
}

pub fn an_unreadable_reply_preserves_both_cursors_without_spinning_test() -> Nil {
  let engine = start(1)
  let known = cursors("work", "stop")
  process.send(next(engine.polls).reply, Ok(#(200, known)))
  let poll = next(engine.polls)
  process.send(poll.reply, Ok(#(200, "{\"work\":\"bad\",\"stop\":9}")))
  assert process.receive(engine.polls, 400) == Error(Nil)
  let assert Ok(retry) = process.receive(engine.polls, 2500)
  assert retry.body == known
  process.send(retry.reply, fake_hub.no_reply)
  assert process.receive(engine.polls, 400) == Error(Nil)
  let assert Ok(retry) = process.receive(engine.polls, 2500)
  assert retry.body == known
  // A correct but immediately repeated reply must not spin either.
  process.send(retry.reply, Ok(#(200, known)))
  assert process.receive(engine.polls, 300) == Error(Nil)
  renewal.stop(engine.tree)
}

/// The first change lands after the claim began but before it returned 204.
pub fn a_work_hint_racing_an_empty_reply_wakes_only_the_head_test() -> Nil {
  let engine = start(4)
  let head = next(engine.claims)
  let first = next(engine.polls)
  assert first.body == cursors("", "")
  assert process.receive(engine.polls, 100) == Error(Nil)
  let latest = cursors("new:1/\"x\"", "stops:08")
  process.send(first.reply, Ok(#(200, latest)))
  let second = next(engine.polls)
  assert second.body == latest
  assert process.receive(engine.claims, 100) == Error(Nil)
  process.send(head.reply, empty)
  let again = next(engine.claims)
  assert again.by == head.by
  assert again.call.key != head.call.key
  process.send(again.reply, empty)
  process.send(second.reply, Ok(#(200, cursors("new:1/\"x\"", "restart"))))
  let third = next(engine.polls)
  assert process.receive(engine.claims, 100) == Error(Nil)
  process.send(third.reply, Ok(#(200, cursors("another", "restart"))))
  assert next(engine.claims).by == head.by
  assert process.receive(engine.claims, 100) == Error(Nil)
  renewal.stop(engine.tree)
}
