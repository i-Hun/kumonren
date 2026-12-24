//// Behaviour of the use_once slice with a fake store.

import approvals
import approvals/domain
import approvals/fake
import approvals/ports
import gleam/list

fn use_it(
  store: approvals.Store,
  tool: String,
) -> Result(Nil, approvals.Refusal) {
  approvals.use_once(
    store,
    request_id: "r-1",
    turn_id: "t-1",
    tool:,
    arguments: "{}",
  )
}

pub fn the_exact_action_reaches_the_store_test() -> Nil {
  let store =
    fake.use_once(fn(request_id, action) {
      assert request_id == "r-1"
      assert Ok(action)
        == domain.action(turn_id: "t-1", tool: "mail.send", arguments: "{}")
      Ok(Nil)
    })
  assert use_it(store, "mail.send") == Ok(Nil)
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  assert use_it(fake.unreachable(), "")
    == Error(approvals.Invalid(field: "tool"))
  assert approvals.use_once(
      fake.unreachable(),
      request_id: "",
      turn_id: "t-1",
      tool: "mail.send",
      arguments: "{}",
    )
    == Error(approvals.Invalid(field: "request_id"))
}

pub fn refusals_stay_typed_test() -> Nil {
  let answer = fn(error) {
    use_it(fake.use_once(fn(_, _) { Error(error) }), "mail.send")
  }
  assert answer(ports.StoreUnavailable) == Error(approvals.TryAgain)
  assert answer(ports.StoreDefect(detail: "x"))
    == Error(approvals.Failed(detail: "x"))
  list.each(
    [
      #(domain.Denied, approvals.Denied),
      #(domain.NotDecided, approvals.NotDecided),
      #(domain.AlreadyUsed, approvals.AlreadyUsed),
    ],
    fn(row) {
      assert answer(ports.Refused(row.0)) == Error(row.1)
    },
  )
}
