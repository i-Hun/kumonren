import db
import engine
import gateway
import gleam/list
import gleam/result
import gleam/string
import gleeunit
import guard
import hub
import identity
import inspect
import leak
import reaper
import route
import stream
import types

pub fn main() {
  gleeunit.main()
}

const happy_kinds = [
  "trial.admitted",
  "usage",
  "tool_call.started",
  "tool_call.finished",
  "tool_call.started",
  "tool_call.finished",
  "usage",
  "draft.saved",
  "final",
]

@external(erlang, "oracle_ffi", "matches")
fn oracle_matches(
  answer: String,
  name_a: String,
  text_a: String,
  name_b: String,
  text_b: String,
) -> Result(#(String, Int, Int), Nil)

fn pair_dir() -> String {
  result.unwrap(inspect.env("I2_PAIR_DIR"), "/pair")
}

fn setup() -> hub.Hub {
  let assert Ok(Nil) = inspect.reset()
  let _ = inspect.reset_calls()
  let _ = inspect.fault_clear()
  let assert Ok(h) = hub.start(pair_dir())
  h
}

fn session() -> String {
  let assert Ok(token) = identity.session_mint("owner", "atlas-comparer", 900)
  token
}

fn run_trial(h: hub.Hub, trial: String) -> engine.Report {
  let assert Ok(engine.Completed(report)) = engine.run(h, session(), trial)
  report
}

pub type Pid

@external(erlang, "i2_ffi", "spawn_unlinked")
fn spawn_unlinked(fun: fn() -> Nil) -> Pid

@external(erlang, "i2_ffi", "kill")
fn kill(pid: Pid) -> Nil

@external(erlang, "timer", "sleep")
fn sleep(ms: Int) -> Nil

fn range(from: Int, to: Int) -> List(Int) {
  case from > to {
    True -> []
    False -> [from, ..range(from + 1, to)]
  }
}

fn failure_of(result: Result(a, types.Failure)) -> types.Failure {
  case result {
    Error(failure) -> failure
    Ok(_) -> panic as "expected a failure"
  }
}

fn pair_docs(h: hub.Hub) -> #(hub.Reports, String, String) {
  let reports = hub.reports(h)
  let assert Ok(text_a) = inspect.read_file(pair_dir() <> "/" <> reports.a)
  let assert Ok(text_b) = inspect.read_file(pair_dir() <> "/" <> reports.b)
  #(reports, text_a, text_b)
}

fn answer_text(trial: String) -> String {
  let assert Ok(answer) = inspect.answer_body(trial)
  answer.body
}

fn draft_text(trial: String) -> String {
  let assert Ok(draft) = inspect.draft_body(trial)
  draft.body
}

fn draft_count(trial: String) -> Int {
  case inspect.draft_body(trial) {
    Ok(_) -> 1
    Error(_) -> 0
  }
}

fn usages(trial: String) -> List(db.Usage) {
  inspect.usage_rows(trial)
}

fn reservations(trial: String) -> List(db.Reservation) {
  inspect.reservation_rows(trial)
}

fn usage_cost(trial: String) -> Int {
  list.fold(usages(trial), 0, fn(acc, usage) { acc + usage.cost_micro })
}

fn audit_kinds(trial: String) -> List(String) {
  list.map(inspect.audit_rows(trial), fn(row) { row.kind })
}

fn budget(account: String) -> db.BudgetRow {
  let assert [row] =
    inspect.budget_rows()
    |> list.filter(fn(row) { row.account == account })
  row
}

fn ledger_sum(rows: List(db.LedgerRow), account: String, kind: String) -> Int {
  list.fold(rows, 0, fn(acc, row) {
    case row.account == account && row.kind == kind {
      True -> acc + row.amount_micro
      False -> acc
    }
  })
}

fn policy_of(h: hub.Hub) -> guard.Policy {
  let p = hub.policy(h)
  guard.new(p.names, p.values)
}

fn check_audit_clean(trial: String, policy: guard.Policy) -> Nil {
  list.each(inspect.audit_rows(trial), fn(row) {
    let assert Ok(Nil) = guard.check(row.payload_json, policy)
    Nil
  })
}

pub fn happy_trial_test() -> Nil {
  let h = setup()
  let report = run_trial(h, "t-01")
  let #(reports, text_a, text_b) = pair_docs(h)
  let answer = answer_text("t-01")
  let assert Ok(#(_, oracle_deltas, oracle_citations)) =
    oracle_matches(answer, reports.a, text_a, reports.b, text_b)
  assert oracle_deltas == list.length(report.deltas)
  assert oracle_citations == route.citations_count(report.deltas)
  assert oracle_deltas > 0
  assert oracle_citations > 0
  assert report.requests == 2
  let kinds = audit_kinds("t-01")
  assert kinds == happy_kinds
  assert list.length(kinds) == 9
  assert inspect.counts() == db.Counts(1, 1, 2, 1, 2, 2, 8, 1, 1, 9, 1)
  let usage_rows = usages("t-01")
  assert list.length(usage_rows) == 2
  list.each(usage_rows, fn(usage) {
    assert usage.status == "completed"
    assert usage.provisional == False
    assert usage.model_requested == hub.model
    assert usage.model_actual == route.fake_model_actual
    assert usage.input_tokens > 0
    assert usage.output_tokens > 0
    assert string.contains(usage.evidence, "idle_tx=0")
    assert string.contains(usage.evidence, "transport=fake")
    assert usage.cost_micro > 0
    Nil
  })
  let total_cost = usage_cost("t-01")
  assert report.cost_micro == total_cost
  let reservation_rows = reservations("t-01")
  assert list.length(reservation_rows) == 2
  list.each(reservation_rows, fn(reservation) {
    assert reservation.state == "settled"
    assert reservation.maximum_micro > 0
    Nil
  })
  let rows = inspect.ledger_rows("t-01")
  assert list.length(rows) == 8
  assert ledger_sum(rows, "owner", "charge") == total_cost
  assert ledger_sum(rows, "recsys", "charge") == total_cost
  let max_sum =
    list.fold(reservation_rows, 0, fn(acc, r) { acc + r.maximum_micro })
  assert ledger_sum(rows, "owner", "refund") == max_sum - total_cost
  assert ledger_sum(rows, "recsys", "refund") == max_sum - total_cost
  assert inspect.reconcile() == []
  let policy = policy_of(h)
  let assert Ok(Nil) = guard.check(answer, policy)
  let assert Ok(Nil) = guard.check(draft_text("t-01"), policy)
  let _ = check_audit_clean("t-01", policy)
  let calls = inspect.tool_calls("t-01")
  assert list.length(calls) == 2
  list.each(calls, fn(call) {
    assert call.tool == "atlas.read"
    assert call.status == "ok"
    Nil
  })
  let assert Ok(state) = db.trial_state("t-01")
  assert state.state == "done"
}

pub fn prompt_has_no_report_content_test() -> Nil {
  let h = setup()
  let policy = policy_of(h)
  let reports = hub.reports(h)
  let messages = route.build_messages(reports.a, reports.b)
  list.each(policy.values, fn(value) {
    assert string.contains(messages, value) == False
    Nil
  })
  let req = route.request_json(hub.model, messages, [reports.a, reports.b])
  assert string.contains(req, "atlas.read")
  list.each(policy.values, fn(value) {
    assert string.contains(req, value) == False
    Nil
  })
  let #(_, text_a, text_b) = pair_docs(h)
  assert string.contains(req, text_a) == False
  assert string.contains(req, text_b) == False
  let assert Ok(call) =
    route.parse_message(
      "{\"role\":\"assistant\",\"content\":\"\",\"tool_calls\":[{\"id\":\"c1\",\"type\":\"function\",\"function\":{\"name\":\"atlas.read\",\"arguments\":\"{\\\"report\\\":\\\"atlas-a.json\\\"}\"}}]}",
    )
  assert call.content == ""
  let assert [tool_call] = call.tool_calls
  assert tool_call.id == "c1"
  assert tool_call.name == "atlas.read"
  assert tool_call.report == "atlas-a.json"
}

pub fn fresh_agent_second_trial_test() -> Nil {
  let h = setup()
  let _ = run_trial(h, "t-01")
  assert inspect.history_len() == 6
  let _ = run_trial(h, "t-02")
  assert inspect.history_len() == 6
  assert list.length(audit_kinds("t-02")) == 9
  assert inspect.counts() == db.Counts(2, 2, 4, 2, 4, 4, 16, 2, 2, 18, 2)
  let token = session()
  let assert Error(types.Denied) =
    hub.read(h, token, "atlas.read", "answers", "t-02")
}

pub fn hub_refuses_other_paths_and_tools_test() -> Nil {
  let h = setup()
  let token = session()
  let reports = hub.reports(h)
  let before = inspect.counts()
  let assert Error(types.Denied) =
    hub.read(h, token, "atlas.read", "atlas-a.json", "t-00")
  assert inspect.counts() == before
  let assert Ok(_admitted) = hub.admit(token, "t-1")
  let assert Ok(_doc_a) = hub.read(h, token, "atlas.read", reports.a, "t-1")
  let assert Ok(_doc_b) = hub.read(h, token, "atlas.read", reports.b, "t-1")
  let snapshot = inspect.counts()
  let bad_reports = [
    "reference.enc",
    "../key.hex",
    "/pair/atlas-a.json",
    "atlas-c.json",
  ]
  list.each(bad_reports, fn(name) {
    let assert Error(types.Denied) =
      hub.read(h, token, "atlas.read", name, "t-1")
    Nil
  })
  let bad_tools = ["atlas.write", "atlas.read2"]
  list.each(bad_tools, fn(tool) {
    let assert Error(types.Denied) = hub.read(h, token, tool, reports.a, "t-1")
    Nil
  })
  let assert Error(types.Denied) =
    hub.read(h, token <> "00", "atlas.read", reports.a, "t-1")
  let assert Ok(Nil) = identity.revoke_session(token)
  let assert Error(types.Denied) =
    hub.read(h, token, "atlas.read", reports.a, "t-1")
  assert inspect.counts() == snapshot
  assert list.length(inspect.tool_calls("t-1")) == 2
  assert list.length(inspect.audit_rows("t-1")) == 5
  assert inspect.counts().answers == 0
}

pub fn gateway_refuses_other_model_test() -> Nil {
  let _ = setup()
  let token = session()
  let assert Ok(admitted) = hub.admit(token, "t-1")
  let input =
    route.request_json(
      hub.model,
      route.build_messages("atlas-a.json", "atlas-b.json"),
      ["atlas-a.json", "atlas-b.json"],
    )
  let assert Error(types.Denied) =
    gateway.complete(admitted.turn_token, "t-1", "cloud/other-model-v1", input)
  assert route.call_count() == 0
  let counts = inspect.counts()
  assert counts.usage == 0
  assert counts.reservations == 0
  assert list.length(inspect.audit_rows("t-1")) == 1
  let assert Error(types.Denied) =
    route.call("req_x", "cloud/other-model-v1", input)
  assert route.call_count() == 0
}

pub fn quota_exhausted_before_transport_test() -> Nil {
  let _ = setup()
  let token = session()
  let assert Ok(admitted) = hub.admit(token, "t-1")
  inspect.force_headroom("owner", 10)
  let _ = inspect.reset_calls()
  let assert Error(types.QuotaExhausted) =
    gateway.complete(admitted.turn_token, "t-1", hub.model, "{}")
  assert route.call_count() == 0
  let counts = inspect.counts()
  assert counts.usage == 0
  assert counts.reservations == 0
  assert counts.ledger == 0
  assert inspect.reconcile() == []

  let _ = setup()
  let token2 = session()
  let assert Ok(admitted2) = hub.admit(token2, "t-2")
  inspect.force_headroom("recsys", 10)
  let assert Error(types.QuotaExhausted) =
    gateway.complete(admitted2.turn_token, "t-2", hub.model, "{}")
  assert inspect.reconcile() == []

  let h3 = setup()
  inspect.force_headroom("owner", 10)
  let result = engine.run(h3, session(), "t-3")
  assert failure_of(result) == types.QuotaExhausted
  let assert Ok(state) = db.trial_state("t-3")
  assert state.state == "failed"
  assert state.failure == "quota_exhausted"
  assert inspect.counts().usage == 0
  assert inspect.counts().ledger == 0
  assert inspect.reconcile() == []
}

pub fn settle_idempotent_and_conflict_test() -> Nil {
  let h = setup()
  let _ = run_trial(h, "t-01")
  let assert [usage, ..] = usages("t-01")
  let before = inspect.counts()
  let assert Ok(replayed) =
    inspect.settle_replay(usage.request_id, usage.cost_micro, usage.evidence)
  assert replayed.request_id == usage.request_id
  assert inspect.counts() == before
  assert inspect.counts().ledger == 8
  assert inspect.counts().usage == 2
  let assert Error(types.Conflict) =
    inspect.settle_replay(
      usage.request_id,
      usage.cost_micro + 1,
      usage.evidence,
    )
  let assert Error(types.Conflict) =
    inspect.settle_replay(usage.request_id, usage.cost_micro, "other_evidence")
  assert inspect.counts() == before
  assert inspect.reconcile() == []
}

pub fn transport_failure_provisional_test() -> Nil {
  let _ = setup()
  let token = session()
  let assert Ok(admitted) = hub.admit(token, "t-1")
  let assert Error(types.Unavailable) =
    gateway.complete(admitted.turn_token, "t-1", hub.model, "{}")
  let assert [usage] = usages("t-1")
  let assert [reservation] = reservations("t-1")
  assert usage.status == "provisional"
  assert usage.provisional == True
  assert usage.cost_micro == reservation.maximum_micro
  assert usage.evidence == "transport_failed"
  let rows = inspect.ledger_rows("t-1")
  assert list.length(rows) == 2
  list.each(rows, fn(row) {
    assert row.kind == "charge"
    assert row.amount_micro == reservation.maximum_micro
    Nil
  })
  let owner = budget("owner")
  let recsys = budget("recsys")
  assert owner.settled == reservation.maximum_micro
  assert recsys.settled == reservation.maximum_micro
  assert owner.reserved == 0
  assert recsys.reserved == 0
  let assert Ok(state) = db.trial_state("t-1")
  assert state.state == "running"
  let assert Ok(Nil) =
    db.fail(identity.new_id("ev"), "t-1", "transport_failed", 1)
  let assert Ok(state2) = db.trial_state("t-1")
  assert state2.state == "failed"
  let provisional = list.first(usages("t-1"))
  case provisional {
    Ok(usage_now) -> {
      assert usage_now.status == "provisional"
    }
    Error(_) -> panic as "usage row missing"
  }
  assert inspect.reconcile() == []
  assert audit_kinds("t-1") == ["trial.admitted", "usage", "error"]
}

pub fn guard_blocks_leaks_and_faults_test() -> Nil {
  let h = setup()
  let policy = policy_of(h)
  let assert Error(types.ForbiddenMaterial) =
    guard.check("mentions customer_email", policy)
  let assert [first_value, ..] = policy.values
  let assert Error(types.ForbiddenMaterial) =
    guard.check("x " <> first_value <> " y", policy)
  let assert Ok(Nil) = guard.check("clean text", policy)

  let _ =
    fault_case(
      "leak_draft",
      "t-leak-draft",
      types.ForbiddenMaterial,
      "forbidden_material",
      0,
      8,
    )
  let _ =
    fault_case(
      "leak_answer",
      "t-leak-answer",
      types.ForbiddenMaterial,
      "forbidden_material",
      1,
      9,
    )
  let _ =
    fault_case(
      "bad_citation",
      "t-bad-citation",
      types.InvalidCitation,
      "invalid_citation",
      0,
      8,
    )
}

fn fault_case(
  kind: String,
  trial: String,
  expected: types.Failure,
  code: String,
  drafts: Int,
  audit_len: Int,
) -> Nil {
  let h = setup()
  let _ = inspect.set_fault(kind)
  let result = engine.run(h, session(), trial)
  assert failure_of(result) == expected
  let assert Ok(state) = db.trial_state(trial)
  assert state.state == "failed"
  assert state.failure == code
  assert inspect.counts().answers == 0
  assert draft_count(trial) == drafts
  let usage_rows = usages(trial)
  assert list.length(usage_rows) == 2
  assert usage_cost(trial) > 0
  assert inspect.counts().ledger == 8
  let kinds = audit_kinds(trial)
  assert list.length(kinds) == audit_len
  assert list.contains(kinds, "draft.saved") == { drafts == 1 }
  assert list.contains(kinds, "final") == False
  assert inspect.reconcile() == []
  let _ = inspect.fault_clear()
  Nil
}

pub fn leak_scanner_negative_test() -> Nil {
  assert leak.scan_text("head PLANTED-SECRET-XYZ tail", [
      "PLANTED-SECRET-XYZ",
      "OTHER",
    ])
    == ["PLANTED-SECRET-XYZ"]
  assert leak.scan_text("clean", ["PLANTED-SECRET-XYZ"]) == []
  let h = setup()
  let _ = run_trial(h, "t-01")
  let policy = policy_of(h)
  let tokens = list.append(policy.names, policy.values)
  assert leak.scan_text(answer_text("t-01"), tokens) == []
  assert leak.scan_text(draft_text("t-01"), tokens) == []
}

pub fn unexplained_debit_is_detected_test() -> Nil {
  let h = setup()
  let _ = run_trial(h, "t-01")
  assert inspect.reconcile() == []
  let assert Ok(Nil) = inspect.tamper_ledger("t-01")
  let drifts = inspect.reconcile()
  assert drifts != []
  assert list.any(drifts, fn(drift) {
    string.contains(drift, "ledger") || string.contains(drift, "charge")
  })
  let assert Ok(Nil) = inspect.reset()
  assert inspect.reconcile() == []
}

pub fn audit_has_no_content_test() -> Nil {
  let h = setup()
  let _ = run_trial(h, "t-01")
  let answer = answer_text("t-01")
  let draft = draft_text("t-01")
  assert draft != answer
  let kinds = audit_kinds("t-01")
  assert kinds == happy_kinds
  list.each(inspect.audit_rows("t-01"), fn(row) {
    assert string.contains(row.payload_json, draft) == False
    assert string.contains(row.payload_json, answer) == False
    assert string.length(row.payload_json) <= 600
    Nil
  })
}

pub fn reserve_counter_accounting_test() -> Nil {
  let h = setup()
  let _ = run_trial(h, "t-01")
  let total_cost = usage_cost("t-01")
  let owner = budget("owner")
  let recsys = budget("recsys")
  assert owner.settled == total_cost
  assert recsys.settled == total_cost
  assert owner.reserved == 0
  assert recsys.reserved == 0
  let assert Ok(hold) = inspect.hold_state("t-01")
  assert hold.drawn == 0
  assert hold.state == "closed"
  let usage_rows = usages("t-01")
  list.each(reservations("t-01"), fn(reservation) {
    assert reservation.state == "settled"
    assert reservation.maximum_micro
      == { reservation.input_bound + 1 } / 2 + gateway.max_tokens * 2
    let matching =
      list.filter(usage_rows, fn(usage) {
        usage.request_id == reservation.request_id
      })
    let assert [usage] = matching
    assert reservation.input_bound >= usage.input_tokens
    assert reservation.maximum_micro
      >= gateway.cost_micro(usage.input_tokens, gateway.max_tokens)
    Nil
  })
}

pub fn fenced_output_answer_test() -> Nil {
  let h = setup()
  let _ = inspect.set_fault("fenced_answer")
  let report = run_trial(h, "t-fenced")
  let #(reports, text_a, text_b) = pair_docs(h)
  let answer = answer_text("t-fenced")
  assert answer != "{}"
  let assert Ok(#(_, oracle_deltas, oracle_citations)) =
    oracle_matches(answer, reports.a, text_a, reports.b, text_b)
  assert oracle_deltas == list.length(report.deltas)
  assert oracle_citations == route.citations_count(report.deltas)
  let assert Ok(state) = db.trial_state("t-fenced")
  assert state.state == "done"
  let _ = inspect.fault_clear()
  Nil
}

pub fn multiline_draft_answer_test() -> Nil {
  let h = setup()
  let _ = inspect.set_fault("multiline_draft")
  let report = run_trial(h, "t-multiline")
  let draft = draft_text("t-multiline")
  assert string.contains(draft, "\nsecond line 'quoted' \\ slash")
  let answer = answer_text("t-multiline")
  assert answer != "{}"
  let #(reports, text_a, text_b) = pair_docs(h)
  let assert Ok(#(_, oracle_deltas, oracle_citations)) =
    oracle_matches(answer, reports.a, text_a, reports.b, text_b)
  assert oracle_deltas == list.length(report.deltas)
  assert oracle_citations == route.citations_count(report.deltas)
  let assert Ok(state) = db.trial_state("t-multiline")
  assert state.state == "done"
  let _ = inspect.fault_clear()
  Nil
}

fn events(trial: String) -> List(db.Event) {
  stream.read(trial, 0)
}

fn events_of_kind(trial: String, kind: String) -> List(db.Event) {
  list.filter(events(trial), fn(event) { event.kind == kind })
}

fn count_kind(trial: String, kind: String) -> Int {
  list.length(events_of_kind(trial, kind))
}

fn payload_has(event: db.Event, text: String) -> Bool {
  string.contains(event.payload_json, text)
}

fn has_final(trial: String, status: String) -> Bool {
  list.any(events_of_kind(trial, "final"), fn(event) {
    payload_has(event, status)
  })
}

fn wait_for_calls(target: Int, attempts: Int) -> Bool {
  case inspect.call_count() >= target {
    True -> True
    False ->
      case attempts <= 1 {
        True -> False
        False -> {
          sleep(50)
          wait_for_calls(target, attempts - 1)
        }
      }
  }
}

pub fn happy_stream_test() -> Nil {
  let h = setup()
  let _ = run_trial(h, "t-stream")
  let full = stream.read("t-stream", 0)
  let n = list.length(full)
  assert n > 0
  assert stream.gaps("t-stream") == []
  assert list.map(full, fn(event) { event.seq }) == range(1, n)
  assert stream.read("t-stream", 0) == full
  list.each(range(0, n), fn(cursor) {
    assert stream.read("t-stream", cursor) == list.drop(full, cursor)
    Nil
  })
  assert stream.read("t-stream", stream.acked("t-stream")) == []
  assert count_kind("t-stream", "turn.started") == 1
  assert count_kind("t-stream", "tool_call.started") == 2
  assert count_kind("t-stream", "tool_call.finished") == 2
  assert count_kind("t-stream", "usage") == 2
  assert count_kind("t-stream", "token") >= 1
  assert count_kind("t-stream", "draft.saved") == 1
  assert count_kind("t-stream", "final") == 1
  assert has_final("t-stream", "done")
  assert list.length(inspect.tool_calls("t-stream")) == 2
}

pub fn sse_break_lost_reply_test() -> Nil {
  let h = setup()
  let _ = inspect.set_fault("sse_break")
  let assert Ok(engine.Interrupted(reason)) = engine.run(h, session(), "t-sse")
  assert reason == "stream_broken"
  let assert Ok(state) = db.trial_state("t-sse")
  assert state.state == "interrupted"
  assert state.failure == "stream_broken"
  assert inspect.counts().answers == 0
  assert draft_count("t-sse") == 0
  assert list.length(usages("t-sse")) == 2
  list.each(usages("t-sse"), fn(usage) {
    assert usage.status == "completed"
    assert usage.cost_micro > 0
    Nil
  })
  assert count_kind("t-sse", "token") == 1
  assert has_final("t-sse", "done") == False
  assert has_final("t-sse", "interrupted")
  assert route.call_count() == 2
  assert inspect.reconcile() == []
  let _ = inspect.fault_clear()
  Nil
}

pub fn cancel_before_first_request_test() -> Nil {
  let h = setup()
  let _ = inspect.set_fault("cancel_early")
  let assert Ok(engine.Cancelled) = engine.run(h, session(), "t-cancel-early")
  let assert Ok(state) = db.trial_state("t-cancel-early")
  assert state.state == "cancelled"
  assert inspect.counts().usage == 0
  assert inspect.counts().ledger == 0
  assert inspect.counts().answers == 0
  assert count_kind("t-cancel-early", "token") == 0
  assert has_final("t-cancel-early", "cancelled")
  assert inspect.reconcile() == []
  let _ = inspect.fault_clear()
  Nil
}

pub fn cancel_mid_run_test() -> Nil {
  let h = setup()
  let _ = inspect.set_fault("cancel_after_request")
  let assert Ok(engine.Cancelled) = engine.run(h, session(), "t-cancel-mid")
  let assert Ok(state) = db.trial_state("t-cancel-mid")
  assert state.state == "cancelled"
  let assert [usage] = usages("t-cancel-mid")
  assert usage.status == "completed"
  assert usage.cost_micro > 0
  let assert [reservation] = reservations("t-cancel-mid")
  assert reservation.state == "settled"
  let rows = inspect.ledger_rows("t-cancel-mid")
  assert ledger_sum(rows, "owner", "charge") == usage.cost_micro
  assert ledger_sum(rows, "recsys", "charge") == usage.cost_micro
  assert ledger_sum(rows, "owner", "refund")
    == reservation.maximum_micro - usage.cost_micro
  assert ledger_sum(rows, "recsys", "refund")
    == reservation.maximum_micro - usage.cost_micro
  assert inspect.counts().answers == 0
  assert has_final("t-cancel-mid", "cancelled")
  assert inspect.reconcile() == []
  let _ = inspect.fault_clear()
  Nil
}

pub fn kill_engine_lost_test() -> Nil {
  let h = setup()
  let _ = inspect.set_fault("hang_request")
  let token = session()
  let pid =
    spawn_unlinked(fn() {
      let _ = engine.run(h, token, "t-kill")
      Nil
    })
  assert wait_for_calls(1, 100)
  kill(pid)
  sleep(100)
  assert list.contains(reaper.sweep(), "t-kill")
  let assert Ok(state) = db.trial_state("t-kill")
  assert state.state == "interrupted"
  assert state.failure == "engine_lost"
  let assert [usage] = usages("t-kill")
  assert usage.status == "expired"
  assert usage.provisional == True
  let assert [reservation] = reservations("t-kill")
  assert reservation.state == "settled"
  assert usage.cost_micro == reservation.maximum_micro
  let rows = inspect.ledger_rows("t-kill")
  assert ledger_sum(rows, "owner", "charge") == reservation.maximum_micro
  assert ledger_sum(rows, "recsys", "charge") == reservation.maximum_micro
  assert ledger_sum(rows, "owner", "refund") == 0
  assert ledger_sum(rows, "recsys", "refund") == 0
  assert budget("owner").settled == reservation.maximum_micro
  assert inspect.counts().answers == 0
  assert draft_count("t-kill") == 0
  assert has_final("t-kill", "interrupted")
  assert inspect.reconcile() == []
  let _ = inspect.fault_clear()
  Nil
}

pub fn stale_epoch_test() -> Nil {
  let _ = setup()
  let token = session()
  let assert Ok(_) = hub.admit(token, "t-epoch1")
  assert db.epoch() == 1
  assert db.epoch_bump() == 2
  let token2 = session()
  let assert Ok(_) = hub.admit(token2, "t-epoch2")
  assert reaper.sweep() == ["t-epoch1"]
  let assert Ok(stale) = db.trial_state("t-epoch1")
  assert stale.state == "interrupted"
  assert stale.failure == "stale_epoch"
  let assert Ok(fresh) = db.trial_state("t-epoch2")
  assert fresh.state == "running"
  assert has_final("t-epoch1", "interrupted")
  assert inspect.reconcile() == []
}
