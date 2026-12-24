//// Behaviour of the decide slice with a fake store.

import approvals
import approvals/domain
import approvals/fake
import approvals/ports
import gleam/list

fn approve(
  store: approvals.Store,
  person: String,
) -> Result(approvals.Outcome, approvals.Refusal) {
  approvals.decide(
    store,
    request_id: "r-1",
    person:,
    action_digest: "sha256:1",
    decision: approvals.Approve,
  )
}

pub fn the_whole_answer_reaches_the_store_test() -> Nil {
  let decisions = [
    #(approvals.Approve, domain.Approve),
    #(approvals.Deny, domain.Deny),
  ]
  list.each(decisions, fn(row) {
    let store =
      fake.decide(fn(answer) {
        assert domain.answered_request_id(answer) == "r-1"
        assert domain.person(answer) == "ann"
        assert domain.seen_digest(answer) == "sha256:1"
        assert domain.decision(answer) == row.1
        Ok(domain.Apply)
      })
    assert approvals.decide(
        store,
        request_id: "r-1",
        person: "ann",
        action_digest: "sha256:1",
        decision: row.0,
      )
      == Ok(approvals.Done)
  })
}

pub fn a_repeat_is_named_test() -> Nil {
  assert approve(fake.decide(fn(_) { Ok(domain.AlreadyDone) }), "ann")
    == Ok(approvals.Repeated)
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  assert approve(fake.unreachable(), "")
    == Error(approvals.Invalid(field: "person"))
}

pub fn refusals_stay_typed_test() -> Nil {
  let answer = fn(error) { approve(fake.decide(fn(_) { Error(error) }), "ann") }
  assert answer(ports.StoreUnavailable) == Error(approvals.TryAgain)
  assert answer(ports.StoreDefect(detail: "x"))
    == Error(approvals.Failed(detail: "x"))
  list.each(
    [
      #(domain.UnknownRequest, approvals.UnknownRequest),
      #(domain.NotAnApprover, approvals.NotAnApprover),
      #(domain.ApprovalStale, approvals.ApprovalStale),
      #(domain.Cancelled, approvals.Cancelled),
      #(domain.AlreadyUsed, approvals.AlreadyUsed),
      #(domain.Expired, approvals.Expired),
      #(domain.AlreadyDecided, approvals.AlreadyDecided),
    ],
    fn(row) {
      assert answer(ports.Refused(row.0)) == Error(row.1)
    },
  )
}
