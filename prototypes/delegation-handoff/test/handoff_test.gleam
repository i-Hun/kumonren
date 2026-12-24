import exchange
import gleam/int
import gleam/io
import gleam/list
import gleam/string
import gleeunit
import planner
import probe
import runtime

pub fn main() {
  gleeunit.main()
}

const race_rounds = 20

const fast_threshold_ms = 1000

fn bool_text(value: Bool) -> String {
  case value {
    True -> "true"
    False -> "false"
  }
}

fn failure_label(failure: runtime.Failure) -> String {
  case failure {
    runtime.Denied -> "denied"
    runtime.Busy -> "busy"
    runtime.Blocked -> "blocked"
    runtime.Stale -> "stale"
    runtime.Conflict -> "conflict"
    runtime.Unavailable -> "unavailable"
    runtime.Cancelled -> "cancelled"
  }
}

fn describe_result(result: Result(runtime.Answer, runtime.Failure)) -> String {
  case result {
    Ok(runtime.Answer(answer)) -> "Ok(" <> answer <> ")"
    Error(failure) -> "Error(" <> failure_label(failure) <> ")"
  }
}

fn counts_text(counts: probe.Counts) -> String {
  "calls="
  <> int.to_string(counts.calls)
  <> " cards="
  <> int.to_string(counts.cards)
  <> " runs="
  <> int.to_string(counts.runs)
  <> " reservations="
  <> int.to_string(counts.reservations)
  <> " queue="
  <> int.to_string(counts.queue)
  <> " results="
  <> int.to_string(counts.results)
  <> " inbox="
  <> int.to_string(counts.inbox)
  <> " charges="
  <> int.to_string(counts.charges)
  <> " steps="
  <> int.to_string(counts.steps)
  <> " active_slots="
  <> int.to_string(counts.active_slots)
}

fn bind(
  rt: runtime.Runtime,
  user: String,
  agent: String,
  family: String,
  ttl: Int,
) -> runtime.Session {
  let assert Ok(session) =
    runtime.bind(rt, runtime.BindRequest(user, agent, family, ttl))
  session
}

fn start(
  rt: runtime.Runtime,
  session: runtime.Session,
  id: String,
  kind: String,
  team: String,
  callable_by: List(String),
) -> runtime.Agent {
  let assert Ok(agent) =
    runtime.start_agent(rt, session, id, kind, team, callable_by)
  agent
}

fn ask(
  caller: runtime.Agent,
  caller_session: runtime.Session,
  target: runtime.Agent,
  target_session: runtime.Session,
  question: String,
  key: String,
) -> Result(runtime.Answer, runtime.Failure) {
  exchange.ask(
    caller,
    caller_session,
    target,
    target_session,
    exchange.AskRequest(question, key, "", ""),
  )
}

pub fn planner_executes_deterministic_steps_test() -> Nil {
  let assert [planner.Extract, planner.Sum, planner.Render] =
    planner.plan("sum 12, 7 and 3")
  let assert Ok("12,7,3") = planner.execute(planner.Extract, "sum 12, 7 and 3")
  let assert Ok("22") = planner.execute(planner.Sum, "12,7,3")
  let assert Ok("22") = planner.execute(planner.Render, "22")
}

pub fn trusted_runtime_denies_foreign_principal_test() -> Nil {
  probe.reset()
  let rt = runtime.start()
  let alice = bind(rt, "alice", "analyst", "personal", 600)
  let bob = bind(rt, "bob", "bob-analyst", "personal", 600)
  let team = bind(rt, "team-beta", "review-agent", "team", 600)
  let _a = start(rt, alice, "analyst", "personal", "", [])
  let b = start(rt, team, "review-agent", "team", "beta", ["alice"])
  let bob_a = start(rt, bob, "bob-analyst", "personal", "", [])
  let before = probe.counts()
  let assert Error(runtime.Denied) =
    ask(bob_a, bob, b, team, "sum 12, 7 and 3", "denied-1")
  assert probe.counts() == before
  runtime.stop(rt)
}

pub fn delegate_executes_private_steps_and_returns_only_result_test() -> Nil {
  probe.reset()
  let rt = runtime.start()
  let alice = bind(rt, "alice", "analyst", "personal", 600)
  let bob = bind(rt, "bob", "bob-analyst", "personal", 600)
  let team = bind(rt, "team-beta", "review-agent", "team", 600)
  let other_session = bind(rt, "alice", "other", "personal", 600)
  let a = start(rt, alice, "analyst", "personal", "", [])
  let b = start(rt, team, "review-agent", "team", "beta", ["alice"])
  let assert Ok(runtime.Answer("22")) =
    ask(a, alice, b, team, "sum 12, 7 and 3", "call-1")
  let other = start(rt, other_session, "other", "personal", "", [])
  let assert Error(runtime.Conflict) =
    ask(other, other_session, b, team, "sum 12, 7 and 3", "call-1")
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
  alice: runtime.Session,
  team: runtime.Session,
) -> #(
  Result(runtime.Answer, runtime.Failure),
  Result(runtime.Answer, runtime.Failure),
)

pub fn concurrent_exchange_test() -> Nil {
  probe.reset()
  let rt = runtime.start()
  let alice = bind(rt, "alice", "analyst", "personal", 600)
  let team = bind(rt, "team-beta", "review-agent", "team", 600)
  let a = start(rt, alice, "analyst", "personal", "", [])
  let b = start(rt, team, "review-agent", "team", "beta", ["alice"])
  let assert #(Ok(runtime.Answer("7")), Error(runtime.Busy)) =
    public_race(a, b, alice, team)
  assert probe.counts().runs == 1
  runtime.stop(rt)
}

pub fn wip_one_shared_slot_admits_one_winner_test() -> Nil {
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

pub fn wip_rollback_releases_shared_slot_test() -> Nil {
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
  let rt = runtime.start()
  let alice = bind(rt, "alice", "analyst", "personal", 600)
  let team = bind(rt, "team-beta", "review-agent", "team", 600)
  let a = start(rt, alice, "analyst", "personal", "", [])
  let b = start(rt, team, "review-agent", "team", "beta", ["alice"])
  let assert Ok(runtime.Answer("7")) =
    ask(a, alice, b, team, "sum 7", "roll-next")
  let assert probe.Counts(
    calls: 2,
    cards: 2,
    runs: 2,
    reservations: 2,
    queue: 2,
    results: 1,
    inbox: 1,
    charges: 1,
    steps: 3,
    active_slots: 0,
  ) = probe.counts()
  runtime.stop(rt)
}

pub fn remaining_blocker_denies_claim_test() -> Nil {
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

pub fn reviewer_change_requires_new_revision_without_rerun_test() -> Nil {
  probe.reset()
  let rt = runtime.start()
  let alice = bind(rt, "alice", "analyst", "personal", 600)
  let team = bind(rt, "team-beta", "review-agent", "team", 600)
  let rev1 = bind(rt, "rev-1", "board", "review", 600)
  let rev2 = bind(rt, "rev-2", "board", "review", 600)
  let a = start(rt, alice, "analyst", "personal", "", [])
  let b = start(rt, team, "review-agent", "team", "beta", ["alice"])
  probe.create_card(
    "card-review-call",
    "review-call",
    "sum 2 and 3",
    "rev-1",
    [],
  )
  let assert Ok(runtime.Answer("5")) =
    ask(a, alice, b, team, "sum 2 and 3", "review-call")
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

pub fn lost_ack_restart_recovery_has_no_duplicates_test() -> Nil {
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
  let alice = bind(rt, "alice", "analyst", "personal", 600)
  let team = bind(rt, "team-beta", "review-agent", "team", 600)
  let a = start(rt, alice, "analyst", "personal", "", [])
  let b = start(rt, team, "review-agent", "team", "beta", ["alice"])
  let assert Ok(runtime.Answer("12")) =
    ask(a, alice, b, team, "sum 9 and 3", "lost-ack")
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
    ask(a, alice, b, team, "sum 9 and 4", "lost-ack")
  runtime.stop(rt)
}

pub fn malformed_and_self_calls_do_not_stick_slot_test() -> Nil {
  probe.reset()
  let rt = runtime.start()
  let alice = bind(rt, "alice", "analyst", "personal", 600)
  let team = bind(rt, "team-beta", "review-agent", "team", 600)
  let a = start(rt, alice, "analyst", "personal", "", [])
  let b = start(rt, team, "review-agent", "team", "beta", ["alice"])
  let old = runtime.start()
  let owner = bind(old, "team-beta", "review-agent", "team", 600)
  let dead = start(old, owner, "review-agent", "team", "beta", ["alice"])
  runtime.stop(old)
  let assert Error(runtime.Unavailable) =
    ask(a, alice, dead, owner, "sum 1", "dead")
  assert probe.counts().runs == 0
  assert probe.counts().active_slots == 0
  let assert Error(runtime.Conflict) =
    ask(a, alice, b, team, "no digits", "bad-input")
  let assert Error(runtime.Conflict) =
    ask(a, alice, b, team, "sum 1", "bad\nkey")
  let assert Error(runtime.Denied) =
    ask(a, alice, a, alice, "sum 1", "self-call")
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
  let assert Ok(runtime.Answer("1")) =
    ask(a, alice, b, team, "sum 1", "good-input")
  runtime.stop(rt)
}

pub fn bind_refuses_unregistered_principal_test() -> Nil {
  probe.reset()
  let rt = runtime.start()
  let sessions_before = probe.session_count()
  let before = probe.counts()
  let assert Error(runtime.Denied) =
    runtime.bind(
      rt,
      runtime.BindRequest("mallory", "review-agent", "team", 300),
    )
  assert probe.session_count() == sessions_before
  assert probe.counts() == before
  runtime.stop(rt)
}

pub fn bind_refuses_wrong_family_test() -> Nil {
  probe.reset()
  let rt = runtime.start()
  let sessions_before = probe.session_count()
  let before = probe.counts()
  let assert Error(runtime.Denied) =
    runtime.bind(rt, runtime.BindRequest("alice", "analyst", "team", 300))
  let assert Error(runtime.Denied) =
    runtime.bind(rt, runtime.BindRequest("alice", "review-agent", "team", 300))
  assert probe.session_count() == sessions_before
  assert probe.counts() == before
  runtime.stop(rt)
}

pub fn bind_refuses_unbounded_lifetime_test() -> Nil {
  probe.reset()
  let rt = runtime.start()
  let sessions_before = probe.session_count()
  let before = probe.counts()
  let assert Error(runtime.Denied) =
    runtime.bind(
      rt,
      runtime.BindRequest("alice", "analyst", "personal", 86_400),
    )
  let assert Error(runtime.Denied) =
    runtime.bind(rt, runtime.BindRequest("alice", "analyst", "personal", -1))
  assert probe.session_count() == sessions_before
  assert probe.counts() == before
  runtime.stop(rt)
}

pub fn session_secret_is_generated_in_database_test() -> Nil {
  probe.reset()
  let rt = runtime.start()
  assert probe.secret_length() == 64
  runtime.stop(rt)
}

pub fn expired_session_is_denied_at_exchange_test() -> Nil {
  probe.reset()
  let rt = runtime.start()
  let alice = bind(rt, "alice", "analyst", "personal", 600)
  let team = bind(rt, "team-beta", "review-agent", "team", 600)
  let a = start(rt, alice, "analyst", "personal", "", [])
  let b = start(rt, team, "review-agent", "team", "beta", ["alice"])
  let assert Ok(expired) =
    runtime.bind(rt, runtime.BindRequest("alice", "analyst", "personal", 0))
  let before = probe.counts()
  let assert Error(runtime.Denied) =
    ask(a, expired, b, team, "sum 1 and 2", "expired-call")
  assert probe.counts() == before
  runtime.stop(rt)
}

pub fn forged_session_signature_is_denied_test() -> Nil {
  probe.reset()
  let rt = runtime.start()
  let alice = bind(rt, "alice", "analyst", "personal", 600)
  let team = bind(rt, "team-beta", "review-agent", "team", 600)
  let a = start(rt, alice, "analyst", "personal", "", [])
  let b = start(rt, team, "review-agent", "team", "beta", ["alice"])
  let forged = runtime.session_from_token(runtime.session_token(alice) <> "00")
  let before = probe.counts()
  let assert Error(runtime.Denied) =
    ask(a, forged, b, team, "sum 1 and 2", "forged-call")
  assert probe.counts() == before
  runtime.stop(rt)
}

pub fn foreign_session_in_delivery_is_denied_test() -> Nil {
  probe.reset()
  let rt = runtime.start()
  let alice = bind(rt, "alice", "analyst", "personal", 600)
  let bob = bind(rt, "bob", "bob-analyst", "personal", 600)
  let team = bind(rt, "team-beta", "review-agent", "team", 600)
  let a = start(rt, alice, "analyst", "personal", "", [])
  let b = start(rt, team, "review-agent", "team", "beta", ["alice"])
  let assert Ok(runtime.Answer("3")) =
    ask(a, alice, b, team, "sum 1 and 2", "delivery-1")
  let before = probe.counts()
  let assert Error(runtime.Denied) =
    exchange.receive_delivery(a, bob, "delivery-1")
  let assert Error(runtime.Denied) =
    exchange.receive_delivery(a, team, "delivery-1")
  assert probe.counts() == before
  runtime.stop(rt)
}

pub fn invoker_session_mismatch_is_denied_test() -> Nil {
  probe.reset()
  let rt = runtime.start()
  let alice = bind(rt, "alice", "analyst", "personal", 600)
  let team = bind(rt, "team-beta", "review-agent", "team", 600)
  let other = bind(rt, "alice", "other", "personal", 600)
  let a = start(rt, alice, "analyst", "personal", "", [])
  let b = start(rt, team, "review-agent", "team", "beta", ["alice"])
  let before = probe.counts()
  let assert Error(runtime.Denied) =
    ask(a, other, b, team, "sum 1 and 2", "mismatch-caller")
  assert probe.counts() == before
  runtime.stop(rt)
}

pub fn target_session_mismatch_is_denied_test() -> Nil {
  probe.reset()
  let rt = runtime.start()
  let alice = bind(rt, "alice", "analyst", "personal", 600)
  let team = bind(rt, "team-beta", "review-agent", "team", 600)
  let a = start(rt, alice, "analyst", "personal", "", [])
  let b = start(rt, team, "review-agent", "team", "beta", ["alice"])
  let before = probe.counts()
  let assert Error(runtime.Denied) =
    ask(a, alice, b, alice, "sum 1 and 2", "mismatch-target")
  assert probe.counts() == before
  runtime.stop(rt)
}

pub fn header_claim_is_denied_test() -> Nil {
  probe.reset()
  let rt = runtime.start()
  let alice = bind(rt, "alice", "analyst", "personal", 600)
  let team = bind(rt, "team-beta", "review-agent", "team", 600)
  let a = start(rt, alice, "analyst", "personal", "", [])
  let b = start(rt, team, "review-agent", "team", "beta", ["alice"])
  let before = probe.counts()
  let assert Error(runtime.Denied) =
    exchange.ask(
      a,
      alice,
      b,
      team,
      exchange.AskRequest("sum 2 and 4", "claim-1", "alice", ""),
    )
  let assert Error(runtime.Denied) =
    exchange.ask(
      a,
      alice,
      b,
      team,
      exchange.AskRequest("sum 2 and 4", "claim-2", "", "review-agent"),
    )
  assert probe.counts() == before
  runtime.stop(rt)
}

fn event_contains(events: List(exchange.TaskEvent), needle: String) -> Bool {
  list.any(events, fn(e) {
    string.contains(e.kind, needle) || string.contains(e.payload, needle)
  })
}

fn frame_contains(frames: List(exchange.SseFrame), needle: String) -> Bool {
  list.any(frames, fn(f) {
    string.contains(f.event, needle) || string.contains(f.data, needle)
  })
}

pub fn private_planner_steps_are_hidden_from_caller_on_every_surface_test() -> Nil {
  probe.reset()
  let rt = runtime.start()
  let alice = bind(rt, "alice", "analyst", "personal", 600)
  let team = bind(rt, "team-beta", "review-agent", "team", 600)
  let a = start(rt, alice, "analyst", "personal", "", [])
  let b = start(rt, team, "review-agent", "team", "beta", ["alice"])
  let assert Ok(runtime.Answer("22")) =
    ask(a, alice, b, team, "sum 12, 7 and 3", "privacy-1")
  let assert Ok(steps) = exchange.private_steps(b, team, "privacy-1")
  let assert [
    exchange.PlannerStep(0, "extract", "12,7,3"),
    exchange.PlannerStep(1, "sum", "22"),
    exchange.PlannerStep(2, "render", "22"),
  ] = steps
  let assert Ok(exchange.ScopedCounts(1, 1, 1, 1, 1, 1, 3, 0, 4)) =
    exchange.counts_view(team)
  let assert Ok(exchange.EventPage(team_next, team_events)) =
    exchange.events_view(team, "card-privacy-1", 0)
  assert team_next > 0
  assert event_contains(team_events, "12,7,3")
  let assert Ok(exchange.SsePage(_, team_frames)) =
    exchange.stream_view(team, "card-privacy-1", 0)
  assert frame_contains(team_frames, "12,7,3")
  let assert Ok(exchange.CardView(
    "card-privacy-1",
    "done",
    1,
    0,
    1,
    _,
    "",
    3,
    True,
  )) = exchange.card_view(team, "card-privacy-1")
  let assert Error(runtime.Denied) =
    exchange.private_steps(b, alice, "privacy-1")
  let assert Error(runtime.Denied) =
    exchange.private_steps(a, alice, "privacy-1")
  let assert Ok([
    exchange.CardSummary("card-privacy-1", "done", "owner", 0, "", 1),
  ]) = exchange.list_view(alice)
  let assert Ok(exchange.ScopedCounts(1, 1, 1, 1, 1, 1, 0, 0, 1)) =
    exchange.counts_view(alice)
  let assert Ok(exchange.EventPage(alice_next, alice_events)) =
    exchange.events_view(alice, "card-privacy-1", 0)
  assert alice_next > 0
  assert alice_events != []
  assert !event_contains(alice_events, "12,7,3")
  assert !event_contains(alice_events, "planner")
  let assert Ok(exchange.SsePage(_, alice_frames)) =
    exchange.stream_view(alice, "card-privacy-1", 0)
  assert alice_frames != []
  assert !frame_contains(alice_frames, "12,7,3")
  assert !frame_contains(alice_frames, "planner")
  let assert Ok(exchange.CardView(
    "card-privacy-1",
    "done",
    1,
    0,
    1,
    _,
    "",
    0,
    False,
  )) = exchange.card_view(alice, "card-privacy-1")
  let assert Ok("22") = exchange.range_view(alice, "card-privacy-1", 0, 2)
  let assert Ok("2") = exchange.range_view(alice, "card-privacy-1", 0, 1)
  let assert Error(runtime.Conflict) =
    exchange.range_view(alice, "card-privacy-1", 0, 3)
  runtime.stop(rt)
}

pub fn reviewer_change_revokes_old_access_on_every_surface_after_restart_test() -> Nil {
  probe.reset()
  let rt = runtime.start()
  let alice = bind(rt, "alice", "analyst", "personal", 600)
  let team = bind(rt, "team-beta", "review-agent", "team", 600)
  let rev1 = bind(rt, "rev-1", "board", "review", 600)
  let rev2 = bind(rt, "rev-2", "board", "review", 600)
  let a = start(rt, alice, "analyst", "personal", "", [])
  let b = start(rt, team, "review-agent", "team", "beta", ["alice"])
  probe.create_card(
    "card-revoke-call",
    "revoke-call",
    "sum 12, 7 and 3",
    "rev-1",
    [],
  )
  let assert Ok(runtime.Answer("22")) =
    ask(a, alice, b, team, "sum 12, 7 and 3", "revoke-call")
  let assert Ok(exchange.Review(old_id, 1, _digest, "rev-1", "requested", v1)) =
    exchange.review_read(rev1, "review-card-revoke-call-1")
  let assert Ok([
    exchange.CardSummary(
      "card-revoke-call",
      "in_review",
      "reviewer",
      0,
      "rev-1",
      1,
    ),
  ]) = exchange.list_view(rev1)
  let assert Ok(exchange.ScopedCounts(1, 1, 1, 1, 1, 1, 0, 1, 2)) =
    exchange.counts_view(rev1)
  let assert Ok(exchange.CardView(
    "card-revoke-call",
    "in_review",
    2,
    1,
    1,
    _,
    "rev-1",
    0,
    False,
  )) = exchange.card_view(rev1, "card-revoke-call")
  let assert Ok(exchange.EventPage(cursor, rev_events)) =
    exchange.events_view(rev1, "card-revoke-call", 0)
  assert cursor > 0
  assert rev_events != []
  assert !event_contains(rev_events, "12,7,3")
  let assert Ok(exchange.SsePage(sse_cursor, rev_frames)) =
    exchange.stream_view(rev1, "card-revoke-call", 0)
  assert sse_cursor > 0
  assert rev_frames != []
  assert !frame_contains(rev_frames, "12,7,3")
  let assert Ok("22") = exchange.range_view(rev1, "card-revoke-call", 0, 2)
  let assert Error(runtime.Denied) =
    exchange.private_steps(b, rev1, "revoke-call")
  let before_change = probe.counts()
  let assert Ok(#(2, _v2)) =
    exchange.change_reviewer(alice, "card-revoke-call", rev2, v1)
  assert probe.counts() == before_change
  let assert Error(runtime.Stale) = exchange.review_read(rev1, old_id)
  let assert Ok([]) = exchange.list_view(rev1)
  let assert Ok(exchange.ScopedCounts(0, 0, 0, 0, 0, 0, 0, 0, 0)) =
    exchange.counts_view(rev1)
  let assert Error(runtime.Stale) = exchange.card_view(rev1, "card-revoke-call")
  let assert Error(runtime.Stale) =
    exchange.events_view(rev1, "card-revoke-call", 0)
  let assert Error(runtime.Stale) =
    exchange.stream_view(rev1, "card-revoke-call", cursor)
  let assert Error(runtime.Stale) =
    exchange.range_view(rev1, "card-revoke-call", 0, 2)
  let assert Error(runtime.Denied) =
    exchange.private_steps(b, rev1, "revoke-call")
  probe.put_env("HANDOFF_TOKEN", runtime.session_token(rev1))
  probe.put_env("HANDOFF_CARD", "card-revoke-call")
  probe.put_env("HANDOFF_REVIEW", old_id)
  probe.put_env("HANDOFF_CURSOR", int.to_string(cursor))
  let assert probe.WorkerResult("reviewer_after_restart", 0, output) =
    probe.run_worker("reviewer_after_restart")
  assert string.contains(output, "LINK stale")
  assert string.contains(output, "CARD stale")
  assert string.contains(output, "EVENTS stale")
  assert string.contains(output, "SSE stale")
  assert string.contains(output, "RANGE stale")
  assert string.contains(output, "LIST ALLOWED n=0")
  assert string.contains(output, "COUNTS cards=0 reviews=0 steps=0 events=0")
  runtime.stop(rt)
}

pub fn resubmit_same_evidence_after_reviewer_change_creates_new_review_without_rerun_or_charge_test() -> Nil {
  probe.reset()
  let rt = runtime.start()
  let alice = bind(rt, "alice", "analyst", "personal", 600)
  let team = bind(rt, "team-beta", "review-agent", "team", 600)
  let rev1 = bind(rt, "rev-1", "board", "review", 600)
  let rev2 = bind(rt, "rev-2", "board", "review", 600)
  let a = start(rt, alice, "analyst", "personal", "", [])
  let b = start(rt, team, "review-agent", "team", "beta", ["alice"])
  probe.create_card(
    "card-resubmit-call",
    "resubmit-call",
    "sum 12, 7 and 3",
    "rev-1",
    [],
  )
  let assert Ok(runtime.Answer("22")) =
    ask(a, alice, b, team, "sum 12, 7 and 3", "resubmit-call")
  let assert Ok(exchange.Review(old_id, 1, digest, "rev-1", "requested", v1)) =
    exchange.review_read(rev1, "review-card-resubmit-call-1")
  let assert Ok(#(2, v2)) =
    exchange.change_reviewer(alice, "card-resubmit-call", rev2, v1)
  let before_counts = probe.counts()
  assert before_counts.charges == 1
  assert before_counts.runs == 1
  assert before_counts.calls == 1
  assert before_counts.steps == 3
  let assert Ok(before_scope) = exchange.counts_view(alice)
  let assert Ok(exchange.Review(new_id, 2, digest2, "rev-2", "requested", _v3)) =
    exchange.resubmit(team, "card-resubmit-call", digest, v2)
  assert digest2 == digest
  assert new_id == "review-card-resubmit-call-2"
  assert probe.counts() == before_counts
  let assert Ok(after_scope) = exchange.counts_view(alice)
  assert after_scope.charges == before_scope.charges
  assert after_scope.runs == before_scope.runs
  assert after_scope.calls == before_scope.calls
  assert after_scope.results == before_scope.results
  assert after_scope.steps == before_scope.steps
  let assert Error(runtime.Stale) = exchange.review_read(rev1, old_id)
  let assert Error(runtime.Stale) =
    exchange.card_view(rev1, "card-resubmit-call")
  let assert Error(runtime.Stale) =
    exchange.range_view(rev1, "card-resubmit-call", 0, 2)
  let assert Ok(exchange.Review(_, _, _, "rev-2", "requested", v3)) =
    exchange.review_read(rev2, new_id)
  let assert Ok([
    exchange.CardSummary(
      "card-resubmit-call",
      "in_review",
      "reviewer",
      0,
      "rev-2",
      1,
    ),
  ]) = exchange.list_view(rev2)
  let assert Ok(exchange.CardView(_, "in_review", _, _, 1, _, "rev-2", 0, False)) =
    exchange.card_view(rev2, "card-resubmit-call")
  let assert Ok(exchange.EventPage(_, events)) =
    exchange.events_view(rev2, "card-resubmit-call", 0)
  assert events != []
  assert !event_contains(events, "12,7,3")
  assert !event_contains(events, "planner")
  let assert Ok(exchange.SsePage(_, frames)) =
    exchange.stream_view(rev2, "card-resubmit-call", 0)
  assert frames != []
  assert !frame_contains(frames, "12,7,3")
  let assert Ok("22") = exchange.range_view(rev2, "card-resubmit-call", 0, 2)
  let assert Ok(exchange.ScopedCounts(1, _, _, _, _, _, 0, 1, _)) =
    exchange.counts_view(rev2)
  let assert Ok(Nil) = exchange.accept_review(rev2, new_id, v3)
  assert probe.counts() == before_counts
  runtime.stop(rt)
}

pub fn restart_recovery_does_not_duplicate_inbox_results_charges_test() -> Nil {
  probe.reset()
  let crash = probe.run_worker("crash")
  let assert probe.WorkerResult("crash", 70, crash_output) = crash
  assert string.contains(crash_output, "WORKER_PID")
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
  let rt = runtime.start()
  let alice = bind(rt, "alice", "analyst", "personal", 600)
  let team = bind(rt, "team-beta", "review-agent", "team", 600)
  let assert Ok(team_before) = exchange.counts_view(team)
  let assert Ok(alice_before) = exchange.counts_view(alice)
  assert team_before.steps == 3
  assert team_before.events == 4
  assert alice_before.steps == 0
  assert alice_before.events == 1
  runtime.stop(rt)
  let recovered = probe.run_worker("recover")
  let assert probe.WorkerResult("recover", 0, recover_output) = recovered
  assert string.contains(recover_output, "RECOVERED 1")
  assert string.contains(recover_output, "A received: 12")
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
  let rt = runtime.start()
  let alice = bind(rt, "alice", "analyst", "personal", 600)
  let team = bind(rt, "team-beta", "review-agent", "team", 600)
  let assert Ok(team_after) = exchange.counts_view(team)
  let assert Ok(alice_after) = exchange.counts_view(alice)
  assert team_after == team_before
  assert alice_after == alice_before
  runtime.stop(rt)
  let again = probe.run_worker("recover")
  let assert probe.WorkerResult("recover", 0, again_output) = again
  assert string.contains(again_output, "RECOVERED 0")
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
}

fn race_round(
  round: Int,
  a: runtime.Agent,
  alice: runtime.Session,
  b: runtime.Agent,
  team: runtime.Session,
) -> Nil {
  case round > race_rounds {
    True -> Nil
    False -> {
      let race =
        probe.ask_race(
          a,
          alice,
          b,
          team,
          "sum 1 and 2",
          "race-" <> int.to_string(round) <> "-a",
          "sum 5 and 6",
          "race-" <> int.to_string(round) <> "-b",
        )
      let pair_ok = case race.first, race.second {
        Ok(runtime.Answer("3")), Error(runtime.Busy) -> True
        Error(runtime.Busy), Ok(runtime.Answer("11")) -> True
        _, _ -> False
      }
      case pair_ok {
        True -> Nil
        False -> {
          io.println(
            "race round "
            <> int.to_string(round)
            <> " blocked="
            <> bool_text(race.blocked)
            <> " first="
            <> describe_result(race.first)
            <> " second="
            <> describe_result(race.second),
          )
          panic as "race round failed"
        }
      }
      case race.blocked {
        True -> Nil
        False -> {
          io.println("race round " <> int.to_string(round) <> " not blocked")
          panic as "race not blocked"
        }
      }
      let expected =
        probe.Counts(
          calls: round,
          cards: round,
          runs: round,
          reservations: round,
          queue: round,
          results: round,
          inbox: round,
          charges: round,
          steps: round * 3,
          active_slots: 0,
        )
      let actual = probe.counts()
      case actual == expected {
        True -> race_round(round + 1, a, alice, b, team)
        False -> {
          io.println(
            "race round " <> int.to_string(round) <> ": " <> counts_text(actual),
          )
          panic as "race counts failed"
        }
      }
    }
  }
}

pub fn simultaneous_asks_admit_exactly_one_of_two_processes_test() -> Nil {
  probe.reset()
  let rt = runtime.start()
  let alice = bind(rt, "alice", "analyst", "personal", 600)
  let team = bind(rt, "team-beta", "review-agent", "team", 600)
  let a = start(rt, alice, "analyst", "personal", "", [])
  let b = start(rt, team, "review-agent", "team", "beta", ["alice"])
  race_round(1, a, alice, b, team)
  assert probe.counts()
    == probe.Counts(
      calls: race_rounds,
      cards: race_rounds,
      runs: race_rounds,
      reservations: race_rounds,
      queue: race_rounds,
      results: race_rounds,
      inbox: race_rounds,
      charges: race_rounds,
      steps: race_rounds * 3,
      active_slots: 0,
    )
  runtime.stop(rt)
}

pub fn slot_released_on_complete_admits_next_public_ask_test() -> Nil {
  probe.reset()
  let rt = runtime.start()
  let alice = bind(rt, "alice", "analyst", "personal", 600)
  let team = bind(rt, "team-beta", "review-agent", "team", 600)
  let a = start(rt, alice, "analyst", "personal", "", [])
  let b = start(rt, team, "review-agent", "team", "beta", ["alice"])
  let assert Ok(runtime.Answer("3")) =
    ask(a, alice, b, team, "sum 1 and 2", "complete-1")
  assert probe.counts().active_slots == 0
  let assert Ok(runtime.Answer("11")) =
    ask(a, alice, b, team, "sum 5 and 6", "complete-2")
  let assert probe.Counts(
    calls: 2,
    cards: 2,
    runs: 2,
    reservations: 2,
    queue: 2,
    results: 2,
    inbox: 2,
    charges: 2,
    steps: 6,
    active_slots: 0,
  ) = probe.counts()
  runtime.stop(rt)
}

pub fn slot_released_on_crash_recovery_admits_next_public_ask_test() -> Nil {
  probe.reset()
  let crash = probe.run_worker("crash_admission")
  let assert probe.WorkerResult("crash_admission", 71, output) = crash
  assert string.contains(output, "WORKER_PID")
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
  let assert probe.AdmissionState(
    "running",
    "running",
    "held",
    "queued",
    "in_progress",
    "crash-admit",
  ) = probe.admission_state("crash-admit")
  let rt = runtime.start()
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
  let assert probe.AdmissionState(
    "rolled_back",
    "rolled_back",
    "released",
    "cancelled",
    "todo",
    "",
  ) = probe.admission_state("crash-admit")
  let alice = bind(rt, "alice", "analyst", "personal", 600)
  let team = bind(rt, "team-beta", "review-agent", "team", 600)
  let a = start(rt, alice, "analyst", "personal", "", [])
  let b = start(rt, team, "review-agent", "team", "beta", ["alice"])
  let assert Ok(runtime.Answer("3")) =
    ask(a, alice, b, team, "sum 1 and 2", "after-crash")
  let assert probe.Counts(
    calls: 2,
    cards: 2,
    runs: 2,
    reservations: 2,
    queue: 2,
    results: 1,
    inbox: 1,
    charges: 1,
    steps: 3,
    active_slots: 0,
  ) = probe.counts()
  runtime.stop(rt)
}

pub fn open_blocker_refuses_public_ask_and_done_blocker_admits_test() -> Nil {
  probe.reset()
  let rt = runtime.start()
  let alice = bind(rt, "alice", "analyst", "personal", 600)
  let team = bind(rt, "team-beta", "review-agent", "team", 600)
  let a = start(rt, alice, "analyst", "personal", "", [])
  let b = start(rt, team, "review-agent", "team", "beta", ["alice"])
  probe.create_card("card-dep", "dep", "sum 1", "", [])
  probe.set_card_done("card-dep")
  probe.create_card("card-open", "open", "sum 2", "", [])
  probe.create_card("card-blocked-public", "blocked-public", "sum 3", "", [
    "card-dep",
    "card-open",
  ])
  let before = probe.counts()
  let assert Error(runtime.Blocked) =
    ask(a, alice, b, team, "sum 3", "blocked-public")
  assert probe.counts() == before
  probe.set_card_done("card-open")
  let assert Ok(runtime.Answer("3")) =
    ask(a, alice, b, team, "sum 3", "blocked-public")
  let assert probe.Counts(
    calls: 1,
    cards: 3,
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

pub fn info_and_competing_ask_return_while_target_executes_test() -> Nil {
  probe.reset()
  let rt = runtime.start()
  let alice = bind(rt, "alice", "analyst", "personal", 600)
  let team = bind(rt, "team-beta", "review-agent", "team", 600)
  let a = start(rt, alice, "analyst", "personal", "", [])
  let b = start(rt, team, "review-agent", "team", "beta", ["alice"])
  // The threshold is intentionally loose (1000 ms): info(B) and the losing
  // ask must return while the holder's execution is frozen by the probe's
  // LOCK TABLE. If they queued behind run B they could not return at all until
  // that lock is released, which happens only after the probe finishes.
  let probe_fun = fn() {
    let before = probe.side_counts()
    let info_start = probe.now_ms()
    let info_result = exchange.agent_info(team, "review-agent")
    let info_ms = probe.now_ms() - info_start
    let ask_start = probe.now_ms()
    let competing = ask(a, alice, b, team, "sum 8 and 9", "locked-loser")
    let ask_ms = probe.now_ms() - ask_start
    let after = probe.side_counts()
    #(before, after, info_result, info_ms, competing, ask_ms)
  }
  let assert #(Ok(runtime.Answer("7")), Ok(data)) =
    probe.while_executing(
      a,
      alice,
      b,
      team,
      "sum 3 and 4",
      "locked-holder",
      probe_fun,
    )
  let #(before, after, info_result, info_ms, competing, ask_ms) = data
  assert before == after
  assert after.runs == before.runs
  assert after.queue == before.queue
  assert after.charges == before.charges
  assert after.reservations == before.reservations
  let assert Ok(info) = info_result
  assert info.agent_id == "review-agent"
  assert info.busy == True
  assert info.active_call_id == "locked-holder"
  let assert Error(runtime.Busy) = competing
  assert info_ms < fast_threshold_ms
  assert ask_ms < fast_threshold_ms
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

pub fn refused_admissions_leave_queue_runs_charges_reservations_unchanged_test() -> Nil {
  probe.reset()
  let rt = runtime.start()
  let alice = bind(rt, "alice", "analyst", "personal", 600)
  let bob = bind(rt, "bob", "bob-analyst", "personal", 600)
  let team = bind(rt, "team-beta", "review-agent", "team", 600)
  let a = start(rt, alice, "analyst", "personal", "", [])
  let b = start(rt, team, "review-agent", "team", "beta", ["alice"])
  let bob_agent = start(rt, bob, "bob-analyst", "personal", "", [])
  let assert Ok(runtime.Answer("3")) =
    ask(a, alice, b, team, "sum 1 and 2", "baseline")
  let before = probe.counts()
  let assert Error(runtime.Conflict) =
    ask(a, alice, b, team, "sum 2 and 3", "baseline")
  assert probe.counts() == before
  let assert Error(runtime.Conflict) =
    ask(a, alice, b, team, "no digits", "refused-malformed")
  assert probe.counts() == before
  let assert Error(runtime.Denied) =
    ask(bob_agent, bob, b, team, "sum 2 and 3", "refused-denied")
  assert probe.counts() == before
  let forged = runtime.session_from_token(runtime.session_token(alice) <> "00")
  let assert Error(runtime.Denied) =
    ask(a, forged, b, team, "sum 2 and 3", "refused-forged")
  assert probe.counts() == before
  probe.create_card("card-ref-open", "ref-open", "sum 9", "", [])
  probe.create_card(
    "card-refused-blocked",
    "refused-blocked",
    "sum 4 and 5",
    "",
    ["card-ref-open"],
  )
  let with_blockers = probe.counts()
  let assert Error(runtime.Blocked) =
    ask(a, alice, b, team, "sum 4 and 5", "refused-blocked")
  assert probe.counts() == with_blockers
  probe.set_card_done("card-ref-open")
  let assert Ok(runtime.Answer("9")) =
    ask(a, alice, b, team, "sum 4 and 5", "refused-blocked")
  let assert probe.Counts(
    calls: 2,
    cards: 3,
    runs: 2,
    reservations: 2,
    queue: 2,
    results: 2,
    inbox: 2,
    charges: 2,
    steps: 6,
    active_slots: 0,
  ) = probe.counts()
  runtime.stop(rt)
}

fn set_worker_env(
  alice: runtime.Session,
  team: runtime.Session,
  key: String,
  question: String,
) -> Nil {
  probe.put_env("HANDOFF_ALICE_TOKEN", runtime.session_token(alice))
  probe.put_env("HANDOFF_TEAM_TOKEN", runtime.session_token(team))
  probe.put_env("HANDOFF_KEY", key)
  probe.put_env("HANDOFF_QUESTION", question)
  Nil
}

fn migration_counts(
  results: Int,
  inbox: Int,
  charges: Int,
  steps: Int,
) -> probe.Counts {
  probe.Counts(
    calls: 1,
    cards: 1,
    runs: 1,
    reservations: 1,
    queue: 1,
    results: results,
    inbox: inbox,
    charges: charges,
    steps: steps,
    active_slots: 0,
  )
}

fn frame_key(frame: exchange.SseFrame) -> String {
  int.to_string(frame.seq) <> "|" <> frame.event <> "|" <> frame.data
}

fn event_key(event: exchange.TaskEvent) -> String {
  int.to_string(event.seq) <> "|" <> event.kind <> "|" <> event.payload
}

fn sse_collect(
  session: runtime.Session,
  card: String,
  cursor: Int,
  limit: Int,
  acc: List(String),
  rounds: Int,
) -> #(List(String), Int) {
  case rounds > 200 {
    True -> #(acc, rounds)
    False -> {
      let assert Ok(exchange.SsePage(next, frames)) =
        exchange.stream_page(session, card, cursor, limit)
      case frames {
        [] -> #(acc, rounds)
        _ -> {
          // simulated reconnect: same cursor, same page must come back
          let assert Ok(exchange.SsePage(next_again, again)) =
            exchange.stream_page(session, card, cursor, limit)
          assert again == frames
          assert next_again == next
          sse_collect(
            session,
            card,
            next,
            limit,
            list.append(acc, list.map(frames, frame_key)),
            rounds + 1,
          )
        }
      }
    }
  }
}

pub fn crash_after_admission_sigkill_recovers_and_readmits_once_test() -> Nil {
  probe.reset()
  let rt = runtime.start()
  let alice = bind(rt, "alice", "analyst", "personal", 600)
  let team = bind(rt, "team-beta", "review-agent", "team", 600)
  set_worker_env(alice, team, "k4-admit", "sum 9 and 3")
  let handle = probe.start_worker("ask_tokens", "after_admit")
  let assert Ok(probe.Paused(point, os_pid)) = probe.wait_paused(handle, 30_000)
  assert point == "after_admit"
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
  let assert probe.AdmissionState(
    call: "running",
    run: "running",
    reservation: "held",
    queue: "queued",
    card: "in_progress",
    active_call_id: "k4-admit",
  ) = probe.admission_state("k4-admit")
  probe.kill9(handle, os_pid)
  let assert probe.WorkerResult("ask_tokens", 137, _) =
    probe.await_worker(handle)
  probe.resume_after_restart()
  let assert probe.AdmissionState(
    call: "rolled_back",
    run: "rolled_back",
    reservation: "released",
    queue: "cancelled",
    card: "todo",
    active_call_id: "",
  ) = probe.admission_state("k4-admit")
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
  let a = start(rt, alice, "analyst", "personal", "", [])
  let b = start(rt, team, "review-agent", "team", "beta", ["alice"])
  let assert Ok(runtime.Answer("12")) =
    ask(a, alice, b, team, "sum 9 and 3", "k4-admit")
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

pub fn crash_after_run_sigkill_rolls_back_and_retry_commits_once_test() -> Nil {
  probe.reset()
  let rt = runtime.start()
  let alice = bind(rt, "alice", "analyst", "personal", 600)
  let team = bind(rt, "team-beta", "review-agent", "team", 600)
  set_worker_env(alice, team, "k4-run", "sum 9 and 3")
  let handle = probe.start_worker("ask_tokens", "after_run")
  let assert Ok(probe.Paused(point, os_pid)) = probe.wait_paused(handle, 30_000)
  assert point == "after_run"
  let assert probe.Counts(
    calls: 1,
    cards: 1,
    runs: 1,
    reservations: 1,
    queue: 1,
    results: 0,
    inbox: 0,
    charges: 0,
    steps: 3,
    active_slots: 1,
  ) = probe.counts()
  probe.kill9(handle, os_pid)
  let assert probe.WorkerResult("ask_tokens", 137, _) =
    probe.await_worker(handle)
  probe.resume_after_restart()
  let assert probe.Counts(
    calls: 1,
    cards: 1,
    runs: 1,
    reservations: 1,
    queue: 1,
    results: 0,
    inbox: 0,
    charges: 0,
    steps: 3,
    active_slots: 0,
  ) = probe.counts()
  probe.put_env("HANDOFF_KEY", "k4-run")
  let assert probe.WorkerResult("recover", 0, recover_output) =
    probe.run_worker("recover")
  assert string.contains(recover_output, "RECOVERED 0")
  assert probe.counts() == migration_counts(0, 0, 0, 3)
  let a = start(rt, alice, "analyst", "personal", "", [])
  let b = start(rt, team, "review-agent", "team", "beta", ["alice"])
  let assert Ok(runtime.Answer("12")) =
    ask(a, alice, b, team, "sum 9 and 3", "k4-run")
  assert probe.counts() == migration_counts(1, 1, 1, 3)
  probe.put_env("HANDOFF_KEY", "")
  runtime.stop(rt)
}

pub fn crash_after_commit_sigkill_lost_ack_recovers_single_delivery_test() -> Nil {
  probe.reset()
  let rt = runtime.start()
  let alice = bind(rt, "alice", "analyst", "personal", 600)
  let team = bind(rt, "team-beta", "review-agent", "team", 600)
  set_worker_env(alice, team, "k4-commit", "sum 9 and 3")
  let handle = probe.start_worker("ask_tokens", "after_commit")
  let assert Ok(probe.Paused(point, os_pid)) = probe.wait_paused(handle, 30_000)
  assert point == "after_commit"
  assert probe.counts() == migration_counts(1, 1, 1, 3)
  let assert probe.DeliveryState(ack: False, delivered: False) =
    probe.delivery_state("k4-commit")
  probe.kill9(handle, os_pid)
  let assert probe.WorkerResult("ask_tokens", 137, _) =
    probe.await_worker(handle)
  probe.put_env("HANDOFF_KEY", "k4-commit")
  let assert probe.WorkerResult("recover", 0, first_output) =
    probe.run_worker("recover")
  assert string.contains(first_output, "RECOVERED 1")
  assert string.contains(first_output, "A received: 12")
  assert probe.counts() == migration_counts(1, 1, 1, 3)
  let assert probe.DeliveryState(ack: True, delivered: True) =
    probe.delivery_state("k4-commit")
  let assert probe.WorkerResult("recover", 0, second_output) =
    probe.run_worker("recover")
  assert string.contains(second_output, "RECOVERED 0")
  assert probe.counts() == migration_counts(1, 1, 1, 3)
  let a = start(rt, alice, "analyst", "personal", "", [])
  let b = start(rt, team, "review-agent", "team", "beta", ["alice"])
  let assert Ok(runtime.Answer("12")) =
    ask(a, alice, b, team, "sum 9 and 3", "k4-commit")
  assert probe.counts() == migration_counts(1, 1, 1, 3)
  probe.put_env("HANDOFF_KEY", "")
  runtime.stop(rt)
}

pub fn stop_session_mid_run_cancels_without_partial_result_test() -> Nil {
  probe.reset()
  let rt = runtime.start()
  let alice = bind(rt, "alice", "analyst", "personal", 600)
  let team = bind(rt, "team-beta", "review-agent", "team", 600)
  set_worker_env(alice, team, "k4-stop-run", "sum 4 and 6")
  let handle = probe.start_worker("ask_tokens", "after_run")
  let assert Ok(probe.Paused(_, _os_pid)) = probe.wait_paused(handle, 30_000)
  let assert Ok(Nil) = runtime.stop_session(alice)
  probe.release(handle)
  let assert probe.WorkerResult("ask_tokens", 0, output) =
    probe.await_worker(handle)
  assert string.contains(output, "ASK Error(cancelled)")
  let assert probe.AdmissionState(
    call: "cancelled",
    run: "cancelled",
    reservation: "released",
    queue: "cancelled",
    card: "todo",
    active_call_id: "",
  ) = probe.admission_state("k4-stop-run")
  assert probe.counts() == migration_counts(0, 0, 0, 3)
  let assert probe.DeliveryState(ack: False, delivered: False) =
    probe.delivery_state("k4-stop-run")
  let assert Error(runtime.Denied) =
    runtime.start_agent(rt, alice, "analyst", "personal", "", [])
  probe.put_env("HANDOFF_TOKEN", runtime.session_token(alice))
  probe.put_env("HANDOFF_KEY", "k4-stop-run")
  let assert probe.WorkerResult("deliver_token", 0, revoked_output) =
    probe.run_worker("deliver_token")
  assert string.contains(revoked_output, "START denied")
  assert probe.counts() == migration_counts(0, 0, 0, 3)
  let alice2 = bind(rt, "alice", "analyst", "personal", 600)
  let a2 = start(rt, alice2, "analyst", "personal", "", [])
  let b = start(rt, team, "review-agent", "team", "beta", ["alice"])
  let assert Error(runtime.Cancelled) =
    ask(a2, alice2, b, team, "sum 4 and 6", "k4-stop-run")
  assert probe.counts() == migration_counts(0, 0, 0, 3)
  let assert Ok(runtime.Answer("3")) =
    ask(a2, alice2, b, team, "sum 1 and 2", "k4-next")
  let assert probe.Counts(
    calls: 2,
    cards: 2,
    runs: 2,
    reservations: 2,
    queue: 2,
    results: 1,
    inbox: 1,
    charges: 1,
    steps: 6,
    active_slots: 0,
  ) = probe.counts()
  probe.put_env("HANDOFF_KEY", "")
  runtime.stop(rt)
}

pub fn stop_session_after_commit_refuses_ack_and_second_delivery_test() -> Nil {
  probe.reset()
  let rt = runtime.start()
  let alice = bind(rt, "alice", "analyst", "personal", 600)
  let team = bind(rt, "team-beta", "review-agent", "team", 600)
  set_worker_env(alice, team, "k4-stop-commit", "sum 12, 7 and 3")
  let handle = probe.start_worker("ask_tokens", "after_commit")
  let assert Ok(probe.Paused(_, _os_pid)) = probe.wait_paused(handle, 30_000)
  assert probe.counts() == migration_counts(1, 1, 1, 3)
  let assert Ok(Nil) = runtime.stop_session(alice)
  probe.release(handle)
  let assert probe.WorkerResult("ask_tokens", 0, output) =
    probe.await_worker(handle)
  assert string.contains(output, "ASK Error(denied)")
  assert probe.counts() == migration_counts(1, 1, 1, 3)
  let assert probe.DeliveryState(ack: False, delivered: False) =
    probe.delivery_state("k4-stop-commit")
  let a = runtime.start_agent(rt, alice, "analyst", "personal", "", [])
  assert a == Error(runtime.Denied)
  probe.put_env("HANDOFF_TOKEN", runtime.session_token(alice))
  probe.put_env("HANDOFF_KEY", "k4-stop-commit")
  let assert probe.WorkerResult("deliver_token", 0, revoked_output) =
    probe.run_worker("deliver_token")
  assert string.contains(revoked_output, "START denied")
  assert probe.counts() == migration_counts(1, 1, 1, 3)
  let assert probe.DeliveryState(ack: False, delivered: False) =
    probe.delivery_state("k4-stop-commit")
  probe.put_env("HANDOFF_KEY", "")
  runtime.stop(rt)
}

pub fn stop_session_with_dead_worker_recovers_orphan_as_cancelled_test() -> Nil {
  probe.reset()
  let rt = runtime.start()
  let alice = bind(rt, "alice", "analyst", "personal", 600)
  let team = bind(rt, "team-beta", "review-agent", "team", 600)
  set_worker_env(alice, team, "k4-stop-dead", "sum 2 and 3")
  let handle = probe.start_worker("ask_tokens", "after_run")
  let assert Ok(probe.Paused(_, os_pid)) = probe.wait_paused(handle, 30_000)
  let assert Ok(Nil) = runtime.stop_session(alice)
  probe.kill9(handle, os_pid)
  let assert probe.WorkerResult("ask_tokens", 137, _) =
    probe.await_worker(handle)
  probe.resume_after_restart()
  let assert probe.AdmissionState(
    call: "cancelled",
    run: "cancelled",
    reservation: "released",
    queue: "cancelled",
    card: "todo",
    active_call_id: "",
  ) = probe.admission_state("k4-stop-dead")
  assert probe.counts() == migration_counts(0, 0, 0, 3)
  let assert probe.DeliveryState(ack: False, delivered: False) =
    probe.delivery_state("k4-stop-dead")
  let alice2 = bind(rt, "alice", "analyst", "personal", 600)
  let a2 = start(rt, alice2, "analyst", "personal", "", [])
  let b = start(rt, team, "review-agent", "team", "beta", ["alice"])
  let assert Error(runtime.Cancelled) =
    ask(a2, alice2, b, team, "sum 2 and 3", "k4-stop-dead")
  assert probe.counts() == migration_counts(0, 0, 0, 3)
  probe.put_env("HANDOFF_KEY", "")
  runtime.stop(rt)
}

pub fn cursor_sse_interruption_has_no_duplicates_and_no_gaps_test() -> Nil {
  probe.reset()
  let rt = runtime.start()
  let alice = bind(rt, "alice", "analyst", "personal", 600)
  let team = bind(rt, "team-beta", "review-agent", "team", 600)
  let a = start(rt, alice, "analyst", "personal", "", [])
  let b = start(rt, team, "review-agent", "team", "beta", ["alice"])
  probe.create_card("card-k4-sse", "k4-sse", "sum 12, 7 and 3", "", [])
  let assert Ok(runtime.Answer("22")) =
    ask(a, alice, b, team, "sum 12, 7 and 3", "k4-sse")
  let assert Ok(exchange.EventPage(next_seq, expected_events)) =
    exchange.events_view(team, "card-k4-sse", 0)
  assert next_seq > 0
  let expected =
    list.sort(list.map(expected_events, event_key), by: string.compare)
  assert expected != []
  let assert Ok(exchange.SsePage(full_cursor, full_frames)) =
    exchange.stream_page(team, "card-k4-sse", 0, 50)
  assert full_cursor == next_seq
  assert list.sort(list.map(full_frames, frame_key), by: string.compare)
    == expected
  let #(keys, rounds) = sse_collect(team, "card-k4-sse", 0, 2, [], 0)
  assert rounds > 1
  assert list.sort(keys, by: string.compare) == expected
  runtime.stop(rt)
}
