import types

pub type Counts {
  Counts(
    trials: Int,
    turns: Int,
    tool_calls: Int,
    holds: Int,
    reservations: Int,
    usage: Int,
    ledger: Int,
    drafts: Int,
    answers: Int,
    audit: Int,
    sessions: Int,
  )
}

pub type Usage {
  Usage(
    request_id: String,
    status: String,
    provisional: Bool,
    input_tokens: Int,
    output_tokens: Int,
    cache_tokens: Int,
    cost_micro: Int,
    model_requested: String,
    model_actual: String,
    route: String,
    evidence: String,
  )
}

pub type Reservation {
  Reservation(
    request_id: String,
    state: String,
    maximum_micro: Int,
    input_bound: Int,
    max_tokens: Int,
    price_version: String,
  )
}

pub type LedgerRow {
  LedgerRow(
    request_id: String,
    account: String,
    seq: Int,
    kind: String,
    amount_micro: Int,
    reason: String,
    price_version: String,
  )
}

pub type AuditRow {
  AuditRow(seq: Int, kind: String, payload_json: String)
}

pub type ToolCallRow {
  ToolCallRow(
    tool: String,
    status: String,
    args_digest: String,
    result_digest: String,
    duration_ms: Int,
  )
}

pub type Answer {
  Answer(body: String, digest: String)
}

pub type Draft {
  Draft(body: String, digest: String)
}

pub type TrialState {
  TrialState(state: String, failure: String)
}

pub type Metrics {
  Metrics(
    state: String,
    failure: String,
    duration_ms: Int,
    usage_count: Int,
    ledger_count: Int,
    audit_count: Int,
    tool_call_count: Int,
    reservation_count: Int,
    answer_digest: String,
    draft_digest: String,
  )
}

pub type Hold {
  Hold(drawn: Int, state: String, amount: Int)
}

pub type BudgetRow {
  BudgetRow(account: String, limit_micro: Int, settled: Int, reserved: Int)
}

pub type Event {
  Event(seq: Int, turn_id: String, kind: String, payload_json: String)
}

@external(erlang, "db_ffi", "reset")
fn reset_ffi() -> Nil

@external(erlang, "db_ffi", "counts")
fn counts_ffi() -> Counts

@external(erlang, "db_ffi", "admit")
fn admit_ffi(
  event_id: String,
  trial_id: String,
  turn_id: String,
  jti: String,
  claims_json: String,
  hold_id: String,
  hold_amount: Int,
  model: String,
) -> Result(Nil, types.Failure)

@external(erlang, "db_ffi", "turn_active")
fn turn_active_ffi(jti: String, trial_id: String) -> Bool

@external(erlang, "db_ffi", "record_tool")
fn record_tool_ffi(
  start_event_id: String,
  finish_event_id: String,
  call_id: String,
  trial_id: String,
  tool: String,
  args_digest: String,
  status: String,
  result_digest: String,
  duration_ms: Int,
) -> Result(Nil, types.Failure)

@external(erlang, "db_ffi", "force_headroom")
fn force_headroom_ffi(account: String, headroom: Int) -> Nil

@external(erlang, "db_ffi", "reserve")
fn reserve_ffi(
  request_id: String,
  trial_id: String,
  model: String,
  price_version: String,
  input_bound: Int,
  max_tokens: Int,
  max_micro: Int,
) -> Result(Reservation, types.Failure)

@external(erlang, "db_ffi", "settle")
fn settle_ffi(
  event_id: String,
  request_id: String,
  status: String,
  provisional: Bool,
  input_tokens: Int,
  output_tokens: Int,
  cache_tokens: Int,
  cost_micro: Int,
  model_requested: String,
  model_actual: String,
  route: String,
  evidence: String,
) -> Result(Usage, types.Failure)

@external(erlang, "db_ffi", "save_draft")
fn save_draft_ffi(
  event_id: String,
  trial_id: String,
  body: String,
  digest: String,
) -> Result(Nil, types.Failure)

@external(erlang, "db_ffi", "finish")
fn finish_ffi(
  event_id: String,
  trial_id: String,
  body: String,
  digest: String,
  duration_ms: Int,
) -> Result(Nil, types.Failure)

@external(erlang, "db_ffi", "fail")
fn fail_ffi(
  event_id: String,
  trial_id: String,
  failure_code: String,
  duration_ms: Int,
) -> Result(Nil, types.Failure)

@external(erlang, "db_ffi", "answer")
fn answer_ffi(trial_id: String) -> Result(Answer, types.Failure)

@external(erlang, "db_ffi", "draft")
fn draft_ffi(trial_id: String) -> Result(Draft, types.Failure)

@external(erlang, "db_ffi", "audit")
fn audit_ffi(trial_id: String) -> List(AuditRow)

@external(erlang, "db_ffi", "usage_rows")
fn usage_rows_ffi(trial_id: String) -> List(Usage)

@external(erlang, "db_ffi", "ledger_rows")
fn ledger_rows_ffi(trial_id: String) -> List(LedgerRow)

@external(erlang, "db_ffi", "reservation_rows")
fn reservation_rows_ffi(trial_id: String) -> List(Reservation)

@external(erlang, "db_ffi", "tool_calls")
fn tool_calls_ffi(trial_id: String) -> List(ToolCallRow)

@external(erlang, "db_ffi", "reconcile")
fn reconcile_ffi() -> List(String)

@external(erlang, "db_ffi", "trial_state")
fn trial_state_ffi(trial_id: String) -> Result(TrialState, types.Failure)

@external(erlang, "db_ffi", "metrics")
fn metrics_ffi(trial_id: String) -> Result(Metrics, types.Failure)

@external(erlang, "db_ffi", "hold_state")
fn hold_state_ffi(trial_id: String) -> Result(Hold, types.Failure)

@external(erlang, "db_ffi", "budget_rows")
fn budget_rows_ffi() -> List(BudgetRow)

@external(erlang, "db_ffi", "event_token")
fn event_token_ffi(
  trial_id: String,
  turn_id: String,
  text: String,
  message_index: Int,
) -> Result(Int, types.Failure)

@external(erlang, "db_ffi", "events_from")
fn events_from_ffi(trial_id: String, cursor: Int) -> List(Event)

@external(erlang, "db_ffi", "acked_seq")
fn acked_seq_ffi(trial_id: String) -> Int

@external(erlang, "db_ffi", "stream_check")
fn stream_check_ffi(trial_id: String) -> List(String)

@external(erlang, "db_ffi", "request_cancel")
fn request_cancel_ffi(trial_id: String) -> Result(Nil, types.Failure)

@external(erlang, "db_ffi", "cancel_requested")
fn cancel_requested_ffi(trial_id: String) -> Bool

@external(erlang, "db_ffi", "cancel_finish")
fn cancel_finish_ffi(
  event_id: String,
  trial_id: String,
) -> Result(Nil, types.Failure)

@external(erlang, "db_ffi", "lose_trial")
fn lose_trial_ffi(
  event_id: String,
  trial_id: String,
  reason: String,
) -> Result(Nil, types.Failure)

@external(erlang, "db_ffi", "running_trials")
fn running_trials_ffi() -> List(String)

@external(erlang, "db_ffi", "stale_trials")
fn stale_trials_ffi(epoch: Int) -> List(String)

@external(erlang, "db_ffi", "epoch")
fn epoch_ffi() -> Int

@external(erlang, "db_ffi", "epoch_bump")
fn epoch_bump_ffi() -> Int

pub fn reset() -> Nil {
  reset_ffi()
}

pub fn counts() -> Counts {
  counts_ffi()
}

pub fn admit(
  event_id: String,
  trial_id: String,
  turn_id: String,
  jti: String,
  claims_json: String,
  hold_id: String,
  hold_amount: Int,
  model: String,
) -> Result(Nil, types.Failure) {
  admit_ffi(
    event_id,
    trial_id,
    turn_id,
    jti,
    claims_json,
    hold_id,
    hold_amount,
    model,
  )
}

pub fn turn_active(jti: String, trial_id: String) -> Bool {
  turn_active_ffi(jti, trial_id)
}

pub fn record_tool(
  start_event_id: String,
  finish_event_id: String,
  call_id: String,
  trial_id: String,
  tool: String,
  args_digest: String,
  status: String,
  result_digest: String,
  duration_ms: Int,
) -> Result(Nil, types.Failure) {
  record_tool_ffi(
    start_event_id,
    finish_event_id,
    call_id,
    trial_id,
    tool,
    args_digest,
    status,
    result_digest,
    duration_ms,
  )
}

pub fn force_headroom(account: String, headroom: Int) -> Nil {
  force_headroom_ffi(account, headroom)
}

pub fn reserve(
  request_id: String,
  trial_id: String,
  model: String,
  price_version: String,
  input_bound: Int,
  max_tokens: Int,
  max_micro: Int,
) -> Result(Reservation, types.Failure) {
  reserve_ffi(
    request_id,
    trial_id,
    model,
    price_version,
    input_bound,
    max_tokens,
    max_micro,
  )
}

pub fn settle(
  event_id: String,
  request_id: String,
  status: String,
  provisional: Bool,
  input_tokens: Int,
  output_tokens: Int,
  cache_tokens: Int,
  cost_micro: Int,
  model_requested: String,
  model_actual: String,
  route: String,
  evidence: String,
) -> Result(Usage, types.Failure) {
  settle_ffi(
    event_id,
    request_id,
    status,
    provisional,
    input_tokens,
    output_tokens,
    cache_tokens,
    cost_micro,
    model_requested,
    model_actual,
    route,
    evidence,
  )
}

pub fn save_draft(
  event_id: String,
  trial_id: String,
  body: String,
  digest: String,
) -> Result(Nil, types.Failure) {
  save_draft_ffi(event_id, trial_id, body, digest)
}

pub fn finish(
  event_id: String,
  trial_id: String,
  body: String,
  digest: String,
  duration_ms: Int,
) -> Result(Nil, types.Failure) {
  finish_ffi(event_id, trial_id, body, digest, duration_ms)
}

pub fn fail(
  event_id: String,
  trial_id: String,
  failure_code: String,
  duration_ms: Int,
) -> Result(Nil, types.Failure) {
  fail_ffi(event_id, trial_id, failure_code, duration_ms)
}

pub fn answer(trial_id: String) -> Result(Answer, types.Failure) {
  answer_ffi(trial_id)
}

pub fn draft(trial_id: String) -> Result(Draft, types.Failure) {
  draft_ffi(trial_id)
}

pub fn audit(trial_id: String) -> List(AuditRow) {
  audit_ffi(trial_id)
}

pub fn usage_rows(trial_id: String) -> List(Usage) {
  usage_rows_ffi(trial_id)
}

pub fn ledger_rows(trial_id: String) -> List(LedgerRow) {
  ledger_rows_ffi(trial_id)
}

pub fn reservation_rows(trial_id: String) -> List(Reservation) {
  reservation_rows_ffi(trial_id)
}

pub fn tool_calls(trial_id: String) -> List(ToolCallRow) {
  tool_calls_ffi(trial_id)
}

pub fn reconcile() -> List(String) {
  reconcile_ffi()
}

pub fn trial_state(trial_id: String) -> Result(TrialState, types.Failure) {
  trial_state_ffi(trial_id)
}

pub fn metrics(trial_id: String) -> Result(Metrics, types.Failure) {
  metrics_ffi(trial_id)
}

pub fn hold_state(trial_id: String) -> Result(Hold, types.Failure) {
  hold_state_ffi(trial_id)
}

pub fn budget_rows() -> List(BudgetRow) {
  budget_rows_ffi()
}

pub fn event_token(
  trial_id: String,
  turn_id: String,
  text: String,
  message_index: Int,
) -> Result(Int, types.Failure) {
  event_token_ffi(trial_id, turn_id, text, message_index)
}

pub fn events_from(trial_id: String, cursor: Int) -> List(Event) {
  events_from_ffi(trial_id, cursor)
}

pub fn acked_seq(trial_id: String) -> Int {
  acked_seq_ffi(trial_id)
}

pub fn stream_check(trial_id: String) -> List(String) {
  stream_check_ffi(trial_id)
}

pub fn request_cancel(trial_id: String) -> Result(Nil, types.Failure) {
  request_cancel_ffi(trial_id)
}

pub fn cancel_requested(trial_id: String) -> Bool {
  cancel_requested_ffi(trial_id)
}

pub fn cancel_finish(
  event_id: String,
  trial_id: String,
) -> Result(Nil, types.Failure) {
  cancel_finish_ffi(event_id, trial_id)
}

pub fn lose_trial(
  event_id: String,
  trial_id: String,
  reason: String,
) -> Result(Nil, types.Failure) {
  lose_trial_ffi(event_id, trial_id, reason)
}

pub fn running_trials() -> List(String) {
  running_trials_ffi()
}

pub fn stale_trials(epoch: Int) -> List(String) {
  stale_trials_ffi(epoch)
}

pub fn epoch() -> Int {
  epoch_ffi()
}

pub fn epoch_bump() -> Int {
  epoch_bump_ffi()
}
