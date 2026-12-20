import gleam/string
import gleeunit
import planner
import probe

pub fn main() {
  gleeunit.main()
}

pub fn planner_executes_deterministic_steps_test() {
  let assert [planner.Extract, planner.Sum, planner.Render] =
    planner.plan("sum 12, 7 and 3")
  let assert Ok("12,7,3") = planner.execute(planner.Extract, "sum 12, 7 and 3")
  let assert Ok("22") = planner.execute(planner.Sum, "12,7,3")
  let assert Ok("22") = planner.execute(planner.Render, "22")
}

import exchange
import runtime

pub fn trusted_runtime_denies_foreign_principal_test() {
  let rt = runtime.start()
  let alice = runtime.bind(rt, "alice")
  let bob = runtime.bind(rt, "bob")
  let _a = runtime.start_agent(rt, alice, "analyst", "personal", "", [])
  let b =
    runtime.start_agent(rt, alice, "review-agent", "team", "beta", [
      "alice",
    ])
  let bob_a = runtime.start_agent(rt, bob, "bob-analyst", "personal", "", [])
  let assert Error(runtime.Denied) =
    exchange.ask(bob_a, b, "sum 12, 7 and 3", "denied-1")
  runtime.stop(rt)
}

pub fn delegate_executes_private_steps_and_returns_only_result_test() {
  probe.reset()
  let rt = runtime.start()
  let alice = runtime.bind(rt, "alice")
  let bob = runtime.bind(rt, "bob")
  let team = runtime.bind(rt, "team-beta")
  let a = runtime.start_agent(rt, alice, "analyst", "personal", "", [])
  let b =
    runtime.start_agent(rt, team, "review-agent", "team", "beta", [
      "alice",
    ])
  let assert Ok(runtime.Answer("22")) =
    exchange.ask(a, b, "sum 12, 7 and 3", "call-1")
  let other = runtime.start_agent(rt, alice, "other", "personal", "", [])
  let assert Error(runtime.Conflict) =
    exchange.ask(other, b, "sum 12, 7 and 3", "call-1")
  let assert Ok(steps) = exchange.private_steps(b, team, "call-1")
  let assert [
    exchange.PlannerStep(0, "extract", "12,7,3"),
    exchange.PlannerStep(1, "sum", "22"),
    exchange.PlannerStep(2, "render", "22"),
  ] = steps
  let assert Error(runtime.Denied) = exchange.private_steps(b, alice, "call-1")
  let assert Error(runtime.Denied) = exchange.private_steps(b, bob, "call-1")
  let assert Error(runtime.Denied) = exchange.private_steps(a, alice, "call-1")
  let assert probe.Counts(
    calls: 1,
    cards: 1,
    runs: 1,
    reservations: 1,
    queue: 1,
    results: 1,
    inbox: 1,
    charges: 1,
    steps: 3,
    active_slots: 0,
  ) = probe.counts()
  runtime.stop(rt)
}

@external(erlang, "db_ffi", "public_race")
fn public_race(
  a: runtime.Agent,
  b: runtime.Agent,
) -> #(
  Result(runtime.Answer, runtime.Failure),
  Result(runtime.Answer, runtime.Failure),
)

pub fn concurrent_exchange_test() {
  probe.reset()
  let rt = runtime.start()
  let alice = runtime.bind(rt, "alice")
  let team = runtime.bind(rt, "team-beta")
  let a = runtime.start_agent(rt, alice, "analyst", "personal", "", [])
  let b =
    runtime.start_agent(rt, team, "review-agent", "team", "beta", [
      "alice",
    ])
  let assert #(Ok(runtime.Answer("7")), Error(runtime.Busy)) = public_race(a, b)
  assert probe.counts().runs == 1
  runtime.stop(rt)
}

pub fn wip_one_shared_slot_admits_one_winner_test() {
  probe.reset()
  let assert probe.Race(probe.Admitted(first), probe.Denied("busy"), True) =
    probe.claim_race("race-a", "sum 1 and 2", "race-b", "sum 3 and 4", "commit")
  let assert probe.Counts(
    calls: 1,
    cards: 1,
    runs: 1,
    reservations: 1,
    queue: 1,
    results: 0,
    inbox: 0,
    charges: 0,
    steps: 0,
    active_slots: 1,
  ) = probe.counts()
  probe.complete_claim(first)
  let assert probe.Counts(
    calls: 1,
    cards: 1,
    runs: 1,
    reservations: 1,
    queue: 1,
    results: 0,
    inbox: 0,
    charges: 0,
    steps: 0,
    active_slots: 0,
  ) = probe.counts()
  let assert probe.Admitted(second) = probe.claim_once("race-b", "sum 3 and 4")
  probe.complete_claim(second)
  let assert probe.Counts(
    calls: 2,
    cards: 2,
    runs: 2,
    reservations: 2,
    queue: 2,
    results: 0,
    inbox: 0,
    charges: 0,
    steps: 0,
    active_slots: 0,
  ) = probe.counts()
}

pub fn wip_rollback_releases_shared_slot_test() {
  probe.reset()
  let assert probe.Race(
    probe.Denied("rolled_back"),
    probe.Admitted(winner),
    True,
  ) = probe.claim_race("roll-a", "sum 5", "roll-b", "sum 6", "rollback")
  let assert probe.Counts(
    calls: 1,
    cards: 1,
    runs: 1,
    reservations: 1,
    queue: 1,
    results: 0,
    inbox: 0,
    charges: 0,
    steps: 0,
    active_slots: 1,
  ) = probe.counts()
  probe.complete_claim(winner)
  let assert probe.Counts(
    calls: 1,
    cards: 1,
    runs: 1,
    reservations: 1,
    queue: 1,
    results: 0,
    inbox: 0,
    charges: 0,
    steps: 0,
    active_slots: 0,
  ) = probe.counts()
}

pub fn remaining_blocker_denies_claim_test() {
  probe.reset()
  probe.create_card("card-blocker-1", "bk-1", "sum 1", "", [])
  probe.create_card("card-blocker-2", "bk-2", "sum 2", "", [])
  probe.set_card_done("card-blocker-1")
  probe.create_card("card-blocked", "blocked", "sum 3", "", [
    "card-blocker-1",
    "card-blocker-2",
  ])
  let assert probe.Denied("blocked") = probe.claim_once("blocked", "sum 3")
  let assert probe.Counts(
    calls: 0,
    cards: 3,
    runs: 0,
    reservations: 0,
    queue: 0,
    results: 0,
    inbox: 0,
    charges: 0,
    steps: 0,
    active_slots: 0,
  ) = probe.counts()
  probe.set_card_done("card-blocker-2")
  let assert probe.Admitted(run) = probe.claim_once("blocked", "sum 3")
  probe.complete_claim(run)
  let assert probe.Counts(
    calls: 1,
    cards: 3,
    runs: 1,
    reservations: 1,
    queue: 1,
    results: 0,
    inbox: 0,
    charges: 0,
    steps: 0,
    active_slots: 0,
  ) = probe.counts()
}

pub fn reviewer_change_requires_new_revision_without_rerun_test() {
  probe.reset()
  let rt = runtime.start()
  let alice = runtime.bind(rt, "alice")
  let team = runtime.bind(rt, "team-beta")
  let rev1 = runtime.bind(rt, "rev-1")
  let rev2 = runtime.bind(rt, "rev-2")
  let a = runtime.start_agent(rt, alice, "analyst", "personal", "", [])
  let b =
    runtime.start_agent(rt, team, "review-agent", "team", "beta", [
      "alice",
    ])
  probe.create_card(
    "card-review-call",
    "review-call",
    "sum 2 and 3",
    "rev-1",
    [],
  )
  let assert Ok(runtime.Answer("5")) =
    exchange.ask(a, b, "sum 2 and 3", "review-call")
  let assert Ok(exchange.Review(old_id, 1, digest, "rev-1", "requested", v1)) =
    exchange.review_read(rev1, "review-card-review-call-1")
  let assert Error(runtime.Denied) = exchange.review_read(rev2, old_id)
  let assert Ok(#(2, v2)) =
    exchange.change_reviewer(alice, "card-review-call", rev2, v1)
  let assert Error(runtime.Stale) = exchange.review_read(rev1, old_id)
  let assert Error(runtime.Stale) = exchange.accept_review(rev1, old_id, v1)
  let assert Error(runtime.Conflict) =
    exchange.resubmit(team, "card-review-call", "deadbeef", v2)
  let assert Ok(exchange.Review(new_id, 2, digest2, "rev-2", "requested", v3)) =
    exchange.resubmit(team, "card-review-call", digest, v2)
  assert digest == digest2
  let assert Ok(_) = exchange.review_read(rev2, new_id)
  let assert Error(runtime.Stale) = exchange.accept_review(rev1, old_id, v1)
  let assert Ok(Nil) = exchange.accept_review(rev2, new_id, v3)
  let assert Error(runtime.Stale) =
    exchange.change_reviewer(alice, "card-review-call", rev1, v3 + 1)
  let assert Error(runtime.Stale) = exchange.accept_review(rev1, old_id, v1)
  let assert probe.Counts(
    calls: 1,
    cards: 1,
    runs: 1,
    reservations: 1,
    queue: 1,
    results: 1,
    inbox: 1,
    charges: 1,
    steps: 3,
    active_slots: 0,
  ) = probe.counts()
  runtime.stop(rt)
}

pub fn lost_ack_restart_recovery_has_no_duplicates_test() {
  probe.reset()
  let crash = probe.run_worker("crash")
  let assert probe.WorkerResult("crash", 70, output) = crash
  assert string.contains(output, "WORKER_PID")
  let assert probe.Counts(
    calls: 1,
    cards: 1,
    runs: 1,
    reservations: 1,
    queue: 1,
    results: 1,
    inbox: 1,
    charges: 1,
    steps: 3,
    active_slots: 0,
  ) = probe.counts()
  let recovered = probe.run_worker("recover")
  let assert probe.WorkerResult("recover", 0, recover_output) = recovered
  assert string.contains(recover_output, "RECOVERED 1")
  assert string.contains(recover_output, "A received: 12")
  let rt = runtime.start()
  let alice = runtime.bind(rt, "alice")
  let team = runtime.bind(rt, "team-beta")
  let a = runtime.start_agent(rt, alice, "analyst", "personal", "", [])
  let b =
    runtime.start_agent(rt, team, "review-agent", "team", "beta", [
      "alice",
    ])
  let assert Ok(runtime.Answer("12")) =
    exchange.ask(a, b, "sum 9 and 3", "lost-ack")
  let assert probe.Counts(
    calls: 1,
    cards: 1,
    runs: 1,
    reservations: 1,
    queue: 1,
    results: 1,
    inbox: 1,
    charges: 1,
    steps: 3,
    active_slots: 0,
  ) = probe.counts()
  let assert probe.WorkerResult("recover", 0, recover_again) =
    probe.run_worker("recover")
  assert string.contains(recover_again, "RECOVERED 0")
  let assert Error(runtime.Conflict) =
    exchange.ask(a, b, "sum 9 and 4", "lost-ack")
  runtime.stop(rt)
}

pub fn malformed_and_self_calls_do_not_stick_slot_test() {
  probe.reset()
  let rt = runtime.start()
  let alice = runtime.bind(rt, "alice")
  let team = runtime.bind(rt, "team-beta")
  let a = runtime.start_agent(rt, alice, "analyst", "personal", "", [])
  let b =
    runtime.start_agent(rt, team, "review-agent", "team", "beta", [
      "alice",
    ])
  let old = runtime.start()
  let owner = runtime.bind(old, "team-beta")
  let dead =
    runtime.start_agent(old, owner, "review-agent", "team", "beta", ["alice"])
  runtime.stop(old)
  let assert Error(runtime.Unavailable) = exchange.ask(a, dead, "sum 1", "dead")
  assert probe.counts().runs == 0
  assert probe.counts().active_slots == 0
  let assert Error(runtime.Conflict) =
    exchange.ask(a, b, "no digits", "bad-input")
  let assert Error(runtime.Conflict) = exchange.ask(a, b, "sum 1", "bad\nkey")
  let assert Error(runtime.Denied) = exchange.ask(a, a, "sum 1", "self-call")
  let assert probe.Counts(
    calls: 0,
    cards: 0,
    runs: 0,
    reservations: 0,
    queue: 0,
    results: 0,
    inbox: 0,
    charges: 0,
    steps: 0,
    active_slots: 0,
  ) = probe.counts()
  let assert Ok(runtime.Answer("1")) = exchange.ask(a, b, "sum 1", "good-input")
  runtime.stop(rt)
}
