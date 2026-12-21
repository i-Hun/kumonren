import runtime

pub type PlannerStep {
  PlannerStep(index: Int, op: String, output: String)
}

pub type AskRequest {
  AskRequest(
    question: String,
    operation_key: String,
    claimed_caller: String,
    claimed_target: String,
  )
}

@external(erlang, "exchange_ffi", "ask")
pub fn ask(
  caller: runtime.Agent,
  caller_session: runtime.Session,
  target: runtime.Agent,
  target_session: runtime.Session,
  request: AskRequest,
) -> Result(runtime.Answer, runtime.Failure)

pub type AgentInfo {
  AgentInfo(
    agent_id: String,
    kind: String,
    team: String,
    busy: Bool,
    active_call_id: String,
  )
}

@external(erlang, "exchange_ffi", "agent_info")
pub fn agent_info(
  session: runtime.Session,
  agent_id: String,
) -> Result(AgentInfo, runtime.Failure)

@external(erlang, "exchange_ffi", "receive_delivery")
pub fn receive_delivery(
  agent: runtime.Agent,
  session: runtime.Session,
  call_id: String,
) -> Result(runtime.Answer, runtime.Failure)

@external(erlang, "exchange_ffi", "private_steps")
pub fn private_steps(
  agent: runtime.Agent,
  session: runtime.Session,
  call_id: String,
) -> Result(List(PlannerStep), runtime.Failure)

pub type CardSummary {
  CardSummary(
    card_id: String,
    state: String,
    role: String,
    step_count: Int,
    reviewer: String,
    result_revision: Int,
  )
}

pub type ScopedCounts {
  ScopedCounts(
    cards: Int,
    calls: Int,
    runs: Int,
    results: Int,
    inbox: Int,
    charges: Int,
    steps: Int,
    reviews: Int,
    events: Int,
  )
}

pub type TaskEvent {
  TaskEvent(seq: Int, kind: String, payload: String)
}

pub type EventPage {
  EventPage(next_seq: Int, events: List(TaskEvent))
}

pub type SseFrame {
  SseFrame(seq: Int, event: String, data: String)
}

pub type SsePage {
  SsePage(cursor: Int, frames: List(SseFrame))
}

pub type CardView {
  CardView(
    card_id: String,
    state: String,
    version: Int,
    review_revision: Int,
    result_revision: Int,
    result_digest: String,
    reviewer: String,
    step_count: Int,
    steps_visible: Bool,
  )
}

@external(erlang, "exchange_ffi", "list_view")
pub fn list_view(
  session: runtime.Session,
) -> Result(List(CardSummary), runtime.Failure)

@external(erlang, "exchange_ffi", "counts_view")
pub fn counts_view(
  session: runtime.Session,
) -> Result(ScopedCounts, runtime.Failure)

@external(erlang, "exchange_ffi", "events_view")
pub fn events_view(
  session: runtime.Session,
  card_id: String,
  after_seq: Int,
) -> Result(EventPage, runtime.Failure)

@external(erlang, "exchange_ffi", "stream_view")
pub fn stream_view(
  session: runtime.Session,
  card_id: String,
  cursor: Int,
) -> Result(SsePage, runtime.Failure)

@external(erlang, "exchange_ffi", "stream_page")
pub fn stream_page(
  session: runtime.Session,
  card_id: String,
  cursor: Int,
  limit: Int,
) -> Result(SsePage, runtime.Failure)

@external(erlang, "exchange_ffi", "card_view")
pub fn card_view(
  session: runtime.Session,
  card_id: String,
) -> Result(CardView, runtime.Failure)

@external(erlang, "exchange_ffi", "range_view")
pub fn range_view(
  session: runtime.Session,
  card_id: String,
  from: Int,
  to: Int,
) -> Result(String, runtime.Failure)

pub type Review {
  Review(
    review_id: String,
    revision: Int,
    digest: String,
    reviewer: String,
    state: String,
    card_version: Int,
  )
}

@external(erlang, "exchange_ffi", "review_read")
pub fn review_read(
  session: runtime.Session,
  review_id: String,
) -> Result(Review, runtime.Failure)

@external(erlang, "exchange_ffi", "change_reviewer")
pub fn change_reviewer(
  session: runtime.Session,
  card_id: String,
  new_reviewer: runtime.Session,
  expected_version: Int,
) -> Result(#(Int, Int), runtime.Failure)

@external(erlang, "exchange_ffi", "resubmit")
pub fn resubmit(
  session: runtime.Session,
  card_id: String,
  digest: String,
  expected_version: Int,
) -> Result(Review, runtime.Failure)

@external(erlang, "exchange_ffi", "accept_review")
pub fn accept_review(
  session: runtime.Session,
  review_id: String,
  expected_version: Int,
) -> Result(Nil, runtime.Failure)
