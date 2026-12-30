//// A question is prepared only when the action requires approval.

import approvals
import approvals/domain
import approvals/ports
import approvals/request/handler
import gleam/list
import gleam/option.{None, Some}

fn command(mode: domain.Mode, arguments: String) -> handler.Command {
  handler.Command(
    mode:,
    request_id: "r-1",
    turn_id: "t-1",
    tool: "mail.send",
    arguments:,
    approvers: ["bob", "ann", "bob"],
    ttl_seconds: 60,
  )
}

pub fn a_question_names_the_action_and_each_approver_once_test() -> Nil {
  let assert Ok(action) =
    domain.action(turn_id: "t-1", tool: "mail.send", arguments: "{}")
  let assert Ok(Some(request)) =
    handler.prepare(command(domain.AlwaysAsk, "{}"))
  assert domain.request_id(request) == "r-1"
  assert domain.requested_action(request) == action
  assert domain.approvers(request) == ["ann", "bob"]
  assert domain.ttl_seconds(request) == 60
}

pub fn the_other_modes_do_not_need_a_valid_question_test() -> Nil {
  list.each(["{}", ""], fn(arguments) {
    assert handler.prepare(command(domain.AlwaysAllow, arguments)) == Ok(None)
    assert handler.prepare(command(domain.AlwaysDeny, arguments))
      == Error(domain.DeniedByMode)
  })
}

pub fn invalid_input_cannot_form_a_question_test() -> Nil {
  assert handler.prepare(command(domain.AlwaysAsk, ""))
    == Error(domain.Invalid(field: "arguments"))
  assert handler.prepare(
      handler.Command(..command(domain.AlwaysAsk, "{}"), approvers: []),
    )
    == Error(domain.Invalid(field: "approvers"))
}

pub fn store_errors_stay_typed_test() -> Nil {
  assert approvals.store_error_to_refusal(ports.StoreUnavailable)
    == approvals.TryAgain
  assert approvals.store_error_to_refusal(ports.StoreDefect(detail: "x"))
    == approvals.Failed(detail: "x")
  list.each(
    [
      #(domain.RequestIdReused, approvals.RequestIdReused),
      #(domain.UnknownRequest, approvals.UnknownRequest),
      #(domain.NotAnApprover, approvals.NotAnApprover),
      #(domain.ApprovalStale, approvals.ApprovalStale),
      #(domain.Cancelled, approvals.Cancelled),
      #(domain.AlreadyUsed, approvals.AlreadyUsed),
      #(domain.Expired, approvals.Expired),
      #(domain.AlreadyDecided, approvals.AlreadyDecided),
      #(domain.Denied, approvals.Denied),
      #(domain.NotDecided, approvals.NotDecided),
    ],
    fn(row) {
      assert approvals.store_error_to_refusal(ports.Refused(row.0)) == row.1
    },
  )
}
