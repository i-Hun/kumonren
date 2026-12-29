//// Behaviour of the cancel slice with a fake store.

import approvals
import approvals/domain
import approvals/fake
import approvals/ports

fn cancel(
  store: approvals.Store,
  turn_id: String,
) -> Result(approvals.Outcome, approvals.Refusal) {
  approvals.cancel(store, request_id: "r-1", turn_id:)
}

pub fn a_request_is_cancelled_test() -> Nil {
  let store = fn(step) {
    fake.cancel(fn(request_id, turn_id) {
      assert request_id == "r-1"
      assert turn_id == "t-1"
      Ok(step)
    })
  }
  assert cancel(store(domain.Apply), "t-1") == Ok(approvals.Done)
  assert cancel(store(domain.AlreadyDone), "t-1") == Ok(approvals.Repeated)
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  assert cancel(fake.unreachable(), "")
    == Error(approvals.Invalid(field: "turn_id"))
  assert approvals.cancel(fake.unreachable(), request_id: "", turn_id: "t-1")
    == Error(approvals.Invalid(field: "request_id"))
}

pub fn store_errors_stay_typed_test() -> Nil {
  let answer = fn(error) {
    cancel(fake.cancel(fn(_, _) { Error(error) }), "t-1")
  }
  assert answer(ports.StoreUnavailable) == Error(approvals.TryAgain)
  assert answer(ports.StoreDefect(detail: "x"))
    == Error(approvals.Failed(detail: "x"))
  assert answer(ports.Refused(domain.AlreadyUsed))
    == Error(approvals.AlreadyUsed)
}
