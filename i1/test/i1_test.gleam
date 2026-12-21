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
import route
import types

pub fn main() {
  gleeunit.main()
}

const happy_kinds = [
  "trial.admitted",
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
  result.unwrap(inspect.env("I1_PAIR_DIR"), "/pair")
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
  let assert Ok(report) = engine.run(h, session(), trial)
  report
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

fn only_usage(trial: String) -> db.Usage {
  let assert [usage] = inspect.usage_rows(trial)
  usage
}

fn only_reservation(trial: String) -> db.Reservation {
  let assert [reservation] = inspect.reservation_rows(trial)
  reservation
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

pub fn happy_trial_test() {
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
  let kinds = audit_kinds("t-01")
  assert kinds == happy_kinds
  assert list.length(kinds) == 8
  assert inspect.counts() == db.Counts(1, 1, 2, 1, 1, 1, 4, 1, 1, 8, 1)
  let usage = only_usage("t-01")
  assert usage.status == "completed"
  assert usage.provisional == False
  assert usage.model_requested == hub.model
  assert usage.model_actual == hub.model
  assert string.contains(usage.evidence, "idle_tx=0")
  let reservation = only_reservation("t-01")
  assert reservation.state == "settled"
  assert reservation.maximum_micro >= usage.cost_micro
  assert usage.cost_micro > 0
  let rows = inspect.ledger_rows("t-01")
  assert list.length(rows) == 4
  assert ledger_sum(rows, "owner", "charge") == usage.cost_micro
  assert ledger_sum(rows, "recsys", "charge") == usage.cost_micro
  assert ledger_sum(rows, "owner", "refund")
    == reservation.maximum_micro - usage.cost_micro
  assert ledger_sum(rows, "recsys", "refund")
    == reservation.maximum_micro - usage.cost_micro
  assert inspect.reconcile() == []
  let policy = policy_of(h)
  let assert Ok(Nil) = guard.check(answer, policy)
  let assert Ok(Nil) = guard.check(draft_text("t-01"), policy)
  let _ = check_audit_clean("t-01", policy)
  let assert Ok(state) = db.trial_state("t-01")
  assert state.state == "done"
}

pub fn fresh_agent_second_trial_test() {
  let h = setup()
  let _ = run_trial(h, "t-01")
  assert inspect.history_len() == 6
  let _ = run_trial(h, "t-02")
  assert inspect.history_len() == 6
  assert list.length(audit_kinds("t-02")) == 8
  assert inspect.counts() == db.Counts(2, 2, 4, 2, 2, 2, 8, 2, 2, 16, 2)
  let token = session()
  let assert Error(types.Denied) =
    hub.read(h, token, "atlas.read", "answers", "t-02")
}

pub fn hub_refuses_other_paths_and_tools_test() {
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

pub fn gateway_refuses_other_model_test() {
  let _ = setup()
  let token = session()
  let assert Ok(admitted) = hub.admit(token, "t-1")
  let input =
    route.build_input("t-1", "atlas-a.json", "{}", "atlas-b.json", "{}")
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

pub fn quota_exhausted_before_transport_test() {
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

pub fn settle_idempotent_and_conflict_test() {
  let h = setup()
  let _ = run_trial(h, "t-01")
  let usage = only_usage("t-01")
  let before = inspect.counts()
  let assert Ok(replayed) =
    inspect.settle_replay(usage.request_id, usage.cost_micro, usage.evidence)
  assert replayed.request_id == usage.request_id
  assert inspect.counts() == before
  assert inspect.counts().ledger == 4
  assert inspect.counts().usage == 1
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

pub fn transport_failure_provisional_test() {
  let _ = setup()
  let token = session()
  let assert Ok(admitted) = hub.admit(token, "t-1")
  let input =
    route.build_input("t-1", "atlas-a.json", "not-json", "atlas-b.json", "{}")
  let assert Error(types.Unavailable) =
    gateway.complete(admitted.turn_token, "t-1", hub.model, input)
  let usage = only_usage("t-1")
  let reservation = only_reservation("t-1")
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
  let provisional = only_usage("t-1")
  assert provisional.status == "provisional"
  assert inspect.reconcile() == []
  assert audit_kinds("t-1") == ["trial.admitted", "usage", "error"]
}

pub fn guard_blocks_leaks_and_faults_test() {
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
      7,
    )
  let _ =
    fault_case(
      "leak_answer",
      "t-leak-answer",
      types.ForbiddenMaterial,
      "forbidden_material",
      1,
      8,
    )
  let _ =
    fault_case(
      "bad_citation",
      "t-bad-citation",
      types.InvalidCitation,
      "invalid_citation",
      0,
      7,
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
  assert inspect.counts().usage == 1
  assert only_usage(trial).cost_micro > 0
  assert inspect.counts().ledger == 4
  let kinds = audit_kinds(trial)
  assert list.length(kinds) == audit_len
  assert list.contains(kinds, "draft.saved") == { drafts == 1 }
  assert list.contains(kinds, "final") == False
  assert inspect.reconcile() == []
  let _ = inspect.fault_clear()
  Nil
}

pub fn leak_scanner_negative_test() {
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

pub fn unexplained_debit_is_detected_test() {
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

pub fn audit_has_no_content_test() {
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
    assert string.length(row.payload_json) <= 400
    Nil
  })
}

pub fn reserve_counter_accounting_test() {
  let h = setup()
  let _ = run_trial(h, "t-01")
  let usage = only_usage("t-01")
  let reservation = only_reservation("t-01")
  let owner = budget("owner")
  let recsys = budget("recsys")
  assert owner.settled == usage.cost_micro
  assert recsys.settled == usage.cost_micro
  assert owner.reserved == 0
  assert recsys.reserved == 0
  let assert Ok(hold) = inspect.hold_state("t-01")
  assert hold.drawn == 0
  assert hold.state == "closed"
  assert reservation.state == "settled"
  assert reservation.maximum_micro
    == { reservation.input_bound + 1 } / 2 + 512 * 2
}
