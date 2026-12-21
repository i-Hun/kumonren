import db
import route
import types.{type Failure}

@external(erlang, "inspect_ffi", "reset")
fn reset_ffi() -> Result(Nil, String)

@external(erlang, "inspect_ffi", "record_json")
fn record_json_ffi(trial_id: String) -> String

@external(erlang, "inspect_ffi", "write_file")
fn write_file_ffi(path: String, text: String) -> Result(Nil, Failure)

@external(erlang, "inspect_ffi", "env")
fn env_ffi(key: String) -> Result(String, String)

@external(erlang, "inspect_ffi", "exit")
fn exit_ffi(code: Int) -> Nil

@external(erlang, "inspect_ffi", "tamper_ledger")
fn tamper_ledger_ffi(trial_id: String) -> Result(Nil, Failure)

@external(erlang, "inspect_ffi", "settle_replay")
fn settle_replay_ffi(
  request_id: String,
  cost_micro: Int,
  evidence: String,
) -> Result(db.Usage, Failure)

@external(erlang, "inspect_ffi", "hold_state")
fn hold_state_ffi(trial_id: String) -> Result(db.Hold, Failure)

@external(erlang, "inspect_ffi", "history_len")
fn history_len_ffi() -> Int

@external(erlang, "inspect_ffi", "history")
fn history_ffi() -> List(String)

@external(erlang, "inspect_ffi", "budget_rows")
fn budget_rows_ffi() -> List(db.BudgetRow)

@external(erlang, "inspect_ffi", "read_file")
fn read_file_ffi(path: String) -> Result(String, Failure)

pub fn reset() -> Result(Nil, String) {
  let _ = route.reset_calls()
  let _ = route.set_fault("none")
  reset_ffi()
}

pub fn record_json(trial_id: String) -> String {
  record_json_ffi(trial_id)
}

pub fn write_file(path: String, text: String) -> Result(Nil, Failure) {
  write_file_ffi(path, text)
}

pub fn env(key: String) -> Result(String, String) {
  env_ffi(key)
}

pub fn exit_code(code: Int) -> Nil {
  exit_ffi(code)
}

pub fn counts() -> db.Counts {
  db.counts()
}

pub fn reconcile() -> List(String) {
  db.reconcile()
}

pub fn metrics(trial_id: String) -> Result(db.Metrics, Failure) {
  db.metrics(trial_id)
}

pub fn answer_body(trial_id: String) -> Result(db.Answer, Failure) {
  db.answer(trial_id)
}

pub fn draft_body(trial_id: String) -> Result(db.Draft, Failure) {
  db.draft(trial_id)
}

pub fn audit_rows(trial_id: String) -> List(db.AuditRow) {
  db.audit(trial_id)
}

pub fn usage_rows(trial_id: String) -> List(db.Usage) {
  db.usage_rows(trial_id)
}

pub fn ledger_rows(trial_id: String) -> List(db.LedgerRow) {
  db.ledger_rows(trial_id)
}

pub fn reservation_rows(trial_id: String) -> List(db.Reservation) {
  db.reservation_rows(trial_id)
}

pub fn tool_calls(trial_id: String) -> List(db.ToolCallRow) {
  db.tool_calls(trial_id)
}

pub fn force_headroom(account: String, headroom: Int) -> Nil {
  db.force_headroom(account, headroom)
}

pub fn tamper_ledger(trial_id: String) -> Result(Nil, Failure) {
  tamper_ledger_ffi(trial_id)
}

pub fn settle_replay(
  request_id: String,
  cost_micro: Int,
  evidence: String,
) -> Result(db.Usage, Failure) {
  settle_replay_ffi(request_id, cost_micro, evidence)
}

pub fn hold_state(trial_id: String) -> Result(db.Hold, Failure) {
  hold_state_ffi(trial_id)
}

pub fn set_fault(kind: String) -> Nil {
  route.set_fault(kind)
}

pub fn fault_clear() -> Nil {
  route.set_fault("none")
}

pub fn call_count() -> Int {
  route.call_count()
}

pub fn reset_calls() -> Nil {
  route.reset_calls()
}

pub fn history_len() -> Int {
  history_len_ffi()
}

pub fn history() -> List(String) {
  history_ffi()
}

pub fn budget_rows() -> List(db.BudgetRow) {
  budget_rows_ffi()
}

pub fn read_file(path: String) -> Result(String, Failure) {
  read_file_ffi(path)
}
