//// The lease of a turn while the engine works on it, against a scripted hub.
//// Three seconds of a claim give a renewal every second.

import engine/fake_hub
import engine/fake_sandbox
import engine/hub_client.{type Call}
import engine/launcher
import engine/model_profile
import engine/personal_script as personal
import engine/turn
import gleam/erlang/process.{type Pid, type Subject}
import gleam/list
import gleam/option.{None}

const claimed =
  hub_client.Turn(
    check: None,
    script: None,
    own_instructions: "",
    delegation: None,
    worktree: None,
    vision: hub_client.TextOnly,
    agent: None,
    profile: model_profile.Guided,
    id: "t1",
    token: "turn-token",
    model: "m",
    reports: ["a", "b"],
    claim_seconds: 3,
    question: "Compare",
    tools: [],
    sandbox: None,
  )

const claim_lost = Ok(#(409, "{\"error\":\"claim_lost\"}"))

type Seen {
  Seen(action: String, call: Call, by: Pid)
}

type Hub {
  Hub(send: hub_client.Send, calls: Subject(Seen), renewals: Subject(Nil))
}

/// Replies by route, reports each call but those about the journal, and signals each renewal. The model
/// answers, without success, when `model` returns.
fn hub(
  model: fn() -> Nil,
  renew: fn() -> fake_hub.Reply,
  end: fake_hub.Reply,
) -> Hub {
  let calls = process.new_subject()
  let renewals = process.new_subject()
  let kept = fake_hub.start(fn(_, _) { fake_hub.no_reply })
  let send = fn(call: Call) {
    let action = fake_hub.action(call)
    case action {
      "events" | "history" | "context" | "steering" -> Nil
      _ -> process.send(calls, Seen(action, call, process.self()))
    }
    case action {
      "events" | "history" | "context" | "steering" -> kept.send(call)
      "model-calls" -> {
        model()
        Ok(#(502, "{\"error\":\"outcome_unknown\"}"))
      }
      "renew" -> {
        process.send(renewals, Nil)
        renew()
      }
      _ -> end
    }
  }
  Hub(send:, calls:, renewals:)
}

const stored = Ok(#(200, "{}"))

pub fn losing_the_lease_during_start_prevents_the_retry_test() -> Nil {
  assert during_start(claim_lost, 2000) == 1
}

pub fn unknown_renewals_do_not_extend_the_sandbox_lease_test() -> Nil {
  assert during_start(fake_hub.no_reply, 3500) >= 2
}

fn during_start(reply: fake_hub.Reply, delay: Int) -> Int {
  let attempts = process.new_subject()
  let seen = process.new_subject()
  let fake =
    fake_sandbox.start(in: launcher.Stopped, seen:, answer: fn(_) {
      fake_sandbox.printed("ok")
    })
  let slow =
    launcher.Launcher(..fake.launcher, start: fn() {
      let result = fake.launcher.start()
      process.sleep(delay)
      result
    })
  let send =
    personal.hub(
      seen,
      model: fn(call) {
        case call.key {
          "model-1" -> personal.bash("work")
          _ -> personal.says("done")
        }
      },
      renew: fn() {
        process.send(attempts, Nil)
        reply
      },
    )
  let end = personal.run(send, slow)
  assert personal.received(seen)
    == ["model-1", "started", "not running: work", "start"]
  assert end == turn.ClaimLost
  list.length(personal.received(attempts))
}

/// The model works until at least that many renewals came, one each second, with
/// time to spare for a slow computer.
fn until_renewed(times: Int) -> fn() -> Nil {
  fn() { process.sleep(times * 1000 + 1500) }
}

fn received(calls: Subject(Seen)) -> List(Seen) {
  case process.receive(calls, within: 0) {
    Ok(call) -> [call, ..received(calls)]
    Error(Nil) -> []
  }
}

/// The renewals, and the actions of all other calls.
fn split(calls: List(Seen)) -> #(List(Seen), List(String)) {
  let #(renewals, others) =
    list.partition(calls, fn(seen) { seen.action == "renew" })
  #(renewals, list.map(others, fn(seen) { seen.action }))
}

fn never() -> fake_hub.Reply {
  process.sleep(60_000)
  fake_hub.no_reply
}

pub fn the_lease_is_renewed_while_the_model_works_and_not_after_test() -> Nil {
  let hub = hub(until_renewed(2), fn() { stored }, stored)
  assert fake_hub.run(hub.send, claimed) == turn.Failed("model_no_answer")
  let made = received(hub.calls)
  let #(renewals, others) = split(made)
  assert others == ["model-calls", "fail"]
  assert list.length(renewals) >= 2
  // A renewal gives up before the next one, a model call may take minutes.
  assert list.all(renewals, fn(seen) {
    seen.call.token == "turn-token"
    && seen.call.key != ""
    && seen.call.timeout_ms == 1000
  })
  let assert Ok(model) =
    list.find(made, fn(seen) { seen.action == "model-calls" })
  assert model.call.timeout_ms > 600_000
  process.sleep(1200)
  assert received(hub.calls) == []
}

pub fn an_unknown_renewal_is_tried_again_test() -> Nil {
  use reply <- list.each([
    fake_hub.no_reply,
    Ok(#(503, "{\"error\":\"try_again\"}")),
  ])
  let hub = hub(until_renewed(2), fn() { reply }, stored)
  assert fake_hub.run(hub.send, claimed) == turn.Failed("model_no_answer")
  let #(renewals, _) = split(received(hub.calls))
  assert list.length(renewals) >= 2
}

/// Six seconds of a claim give a renewal every two seconds, so a repeat that
/// waits a whole period comes too late here.
pub fn an_unknown_renewal_is_repeated_after_a_second_test() -> Nil {
  let hub =
    hub(fn() { process.sleep(60_000) }, fn() { fake_hub.no_reply }, stored)
  let turn = hub_client.Turn(..claimed, claim_seconds: 6)
  let engine = process.spawn_unlinked(fn() { fake_hub.run(hub.send, turn) })
  let assert Ok(Nil) = process.receive(hub.renewals, within: 5000)
  let repeated = process.receive(hub.renewals, within: 1700)
  process.kill(engine)
  assert repeated == Ok(Nil)
}

pub fn a_lost_renewal_interrupts_the_comparison_without_reporting_failure_test() -> Nil {
  let hub = hub(until_renewed(2), fn() { claim_lost }, claim_lost)
  assert fake_hub.run(hub.send, claimed) == turn.ClaimLost
  let made = received(hub.calls)
  assert list.map(made, fn(seen) { seen.action }) == ["model-calls", "renew"]
  assert list.all(made, fn(seen) { !process.is_alive(seen.by) })
}

pub fn a_turn_does_not_wait_for_a_renewal_test() -> Nil {
  let hub = hub(until_renewed(1), never, stored)
  assert fake_hub.run(hub.send, claimed) == turn.Failed("model_no_answer")
  let assert #([renewal], ["model-calls", "fail"]) = split(received(hub.calls))
  assert !process.is_alive(renewal.by)
}

pub fn a_renewal_does_not_outlive_a_killed_turn_test() -> Nil {
  let hub = hub(fn() { process.sleep(60_000) }, fn() { stored }, stored)
  let engine = process.spawn_unlinked(fn() { fake_hub.run(hub.send, claimed) })
  let assert Ok(Nil) = process.receive(hub.renewals, within: 4000)
  process.kill(engine)
  let made = received(hub.calls)
  let assert #([_, ..], ["model-calls"]) = split(made)
  process.sleep(1200)
  assert list.all(made, fn(seen) { !process.is_alive(seen.by) })
  assert received(hub.calls) == []
}

pub fn a_renewal_is_done_lost_or_unknown_test() -> Nil {
  let renew = fn(reply) { hub_client.renew(fn(_) { reply }, claimed) }
  assert renew(Ok(#(200, "{\"state\":\"running\"}"))) == hub_client.Renewed
  assert renew(claim_lost) == hub_client.Lost
  assert renew(Ok(#(401, "{}"))) == hub_client.Lost
  assert renew(Ok(#(409, "{\"error\":\"turn_stopped\"}"))) == hub_client.Stopped
  assert renew(fake_hub.no_reply) == hub_client.RenewalUnknown
  assert renew(Ok(#(500, "{}"))) == hub_client.RenewalUnknown
}

pub fn a_renewal_comes_every_third_of_the_claim_test() -> Nil {
  let period = fn(claim_seconds) {
    hub_client.renew_period_ms(hub_client.Turn(..claimed, claim_seconds:))
  }
  assert period(4) == 1333
  assert period(1) == 1000
  // A person who stops the turn does not wait for a third of a long claim.
  assert period(15) == 5000
  assert period(60) == 5000
}
