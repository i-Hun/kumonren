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
