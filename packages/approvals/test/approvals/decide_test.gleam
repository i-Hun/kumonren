//// An answer names the exact question and digest that the approver saw.

import approvals/decide/handler
import approvals/domain
import gleam/list

fn answer(person: String, decision: domain.Decision) -> handler.Command {
  handler.Command(
    request_id: "r-1",
    person:,
    action_digest: "sha256:1",
    decision:,
  )
}

pub fn an_answer_keeps_the_exact_digest_and_decision_test() -> Nil {
  list.each([domain.Approve, domain.Deny], fn(decision) {
    let assert Ok(checked) = handler.checked(answer("ann", decision))
    assert domain.answered_request_id(checked) == "r-1"
    assert domain.person(checked) == "ann"
    assert domain.seen_digest(checked) == "sha256:1"
    assert domain.decision(checked) == decision
  })
}

pub fn an_answer_needs_an_approver_test() -> Nil {
  assert handler.checked(answer("", domain.Approve))
    == Error(domain.Invalid(field: "person"))
}
