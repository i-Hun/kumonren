//// Behaviour of the request slice with a fake store.

import approvals
import approvals/domain
import approvals/fake
import approvals/ports
import gleam/list

fn ask(
  store: approvals.Store,
  mode: approvals.Mode,
  arguments: String,
) -> Result(approvals.Permission, approvals.Refusal) {
  approvals.request(
    store,
    mode:,
    request_id: "r-1",
    turn_id: "t-1",
    tool: "mail.send",
    arguments:,
    approvers: ["bob", "ann", "bob"],
    ttl_seconds: 60,
  )
}

pub fn a_question_is_stored_and_waits_test() -> Nil {
  let assert Ok(action) =
    domain.action(turn_id: "t-1", tool: "mail.send", arguments: "{}")
  let store =
    fake.request(fn(request) {
      assert domain.request_id(request) == "r-1"
      assert domain.requested_action(request) == action
      assert domain.approvers(request) == ["ann", "bob"]
      assert domain.ttl_seconds(request) == 60
      Ok(Nil)
    })
  assert ask(store, approvals.AlwaysAsk, "{}")
    == Ok(approvals.Waiting(action_digest: domain.digest(action)))
}

pub fn the_other_modes_never_reach_the_store_test() -> Nil {
  // The input is not checked either: nothing is stored.
  list.each(["{}", ""], fn(arguments) {
    assert ask(fake.unreachable(), approvals.AlwaysAllow, arguments)
      == Ok(approvals.Allowed)
    assert ask(fake.unreachable(), approvals.AlwaysDeny, arguments)
      == Error(approvals.DeniedByMode)
  })
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  assert ask(fake.unreachable(), approvals.AlwaysAsk, "")
    == Error(approvals.Invalid(field: "arguments"))
  assert approvals.request(
      fake.unreachable(),
      mode: approvals.AlwaysAsk,
      request_id: "r-1",
      turn_id: "t-1",
      tool: "mail.send",
      arguments: "{}",
      approvers: [],
      ttl_seconds: 60,
    )
    == Error(approvals.Invalid(field: "approvers"))
}

pub fn store_errors_stay_typed_test() -> Nil {
  let answer = fn(error) {
    ask(fake.request(fn(_) { Error(error) }), approvals.AlwaysAsk, "{}")
  }
  assert answer(ports.StoreUnavailable) == Error(approvals.TryAgain)
  assert answer(ports.StoreDefect(detail: "x"))
    == Error(approvals.Failed(detail: "x"))
  assert answer(ports.Refused(domain.RequestIdReused))
    == Error(approvals.RequestIdReused)
}
