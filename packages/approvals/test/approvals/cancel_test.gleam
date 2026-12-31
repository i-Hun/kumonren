//// Only a named turn can take a named question back.

import approvals/cancel/handler
import approvals/domain

pub fn cancelling_needs_a_request_id_and_turn_test() -> Nil {
  assert handler.checked(handler.Command(request_id: "r-1", turn_id: ""))
    == Error(domain.Invalid(field: "turn_id"))
  assert handler.checked(handler.Command(request_id: "", turn_id: "t-1"))
    == Error(domain.Invalid(field: "request_id"))
}
