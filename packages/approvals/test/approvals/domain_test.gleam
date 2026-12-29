//// Every transition and every input rule, without a database.

import approval_rules
import approvals/domain.{
  Ahead, AlreadyDecided, AlreadyDone, AlreadyUsed, Apply, ApprovalStale, Approve,
  Cancelled, Denied, Deny, Expired, Invalid, IsApproved, IsCancelled, IsDenied,
  IsOpen, IsUsed, NotAnApprover, NotDecided, Passed, UnknownRequest,
}
import gleam/list
import gleam/option.{None, Some}
import gleam/string

const states = [IsOpen, IsApproved, IsDenied, IsUsed, IsCancelled]

fn action(turn_id: String, tool: String, arguments: String) -> domain.Action {
  let assert Ok(action) = domain.action(turn_id:, tool:, arguments:)
  action
}

fn stored(state: domain.State, deadline: domain.Deadline) -> domain.Stored {
  domain.Stored(
    turn_id: "t",
    tool: "mail.send",
    action_digest: domain.digest(action("t", "mail.send", "{}")),
    approvers: ["ann", "bob"],
    decided_by: case state {
      IsOpen | IsCancelled -> None
      IsApproved | IsDenied | IsUsed -> Some("ann")
    },
    state:,
    deadline:,
  )
}

fn answer(
  person: String,
  arguments: String,
  decision: domain.Decision,
) -> domain.Answer {
  let assert Ok(answer) =
    domain.answer(
      request_id: "r",
      person:,
      action_digest: domain.digest(action("t", "mail.send", arguments)),
      decision:,
    )
  answer
}

pub fn every_decision_test() -> Nil {
  let rows = [
    #(IsOpen, Ahead, "ann", Approve, Ok(Apply)),
    #(IsOpen, Ahead, "ann", Deny, Ok(Apply)),
    #(IsOpen, Passed, "ann", Approve, Error(Expired)),
    #(IsOpen, Passed, "ann", Deny, Error(Expired)),
    #(IsApproved, Ahead, "ann", Approve, Ok(AlreadyDone)),
    #(IsApproved, Ahead, "ann", Deny, Error(AlreadyDecided)),
    #(IsApproved, Ahead, "bob", Approve, Error(AlreadyDecided)),
    #(IsApproved, Ahead, "bob", Deny, Error(AlreadyDecided)),
    #(IsApproved, Passed, "ann", Approve, Error(Expired)),
    #(IsApproved, Passed, "bob", Deny, Error(Expired)),
    #(IsDenied, Ahead, "ann", Deny, Ok(AlreadyDone)),
    #(IsDenied, Ahead, "ann", Approve, Error(AlreadyDecided)),
    #(IsDenied, Ahead, "bob", Deny, Error(AlreadyDecided)),
    #(IsDenied, Passed, "ann", Deny, Ok(AlreadyDone)),
    #(IsDenied, Passed, "ann", Approve, Error(AlreadyDecided)),
    #(IsUsed, Ahead, "ann", Approve, Error(AlreadyUsed)),
    #(IsUsed, Passed, "ann", Deny, Error(AlreadyUsed)),
    #(IsCancelled, Ahead, "ann", Approve, Error(Cancelled)),
    #(IsCancelled, Passed, "ann", Deny, Error(Cancelled)),
  ]
  list.each(rows, fn(row) {
    let #(state, deadline, person, decision, expected) = row
    assert domain.decide(
        stored(state, deadline),
        answer(person, "{}", decision),
      )
      == expected
  })
}

pub fn a_stranger_is_refused_before_any_other_check_test() -> Nil {
  use state <- list.each(states)
  use deadline <- list.each([Ahead, Passed])
  assert domain.decide(stored(state, deadline), answer("eve", "[]", Approve))
    == Error(NotAnApprover)
}

pub fn a_decision_on_another_action_is_stale_in_every_state_test() -> Nil {
  use state <- list.each(states)
  use deadline <- list.each([Ahead, Passed])
  assert domain.decide(stored(state, deadline), answer("ann", "[]", Approve))
    == Error(ApprovalStale)
}

pub fn every_use_test() -> Nil {
  let rows = [
    #(IsOpen, Ahead, Error(NotDecided)),
    #(IsOpen, Passed, Error(Expired)),
    #(IsApproved, Ahead, Ok(Nil)),
    #(IsApproved, Passed, Error(Expired)),
    #(IsDenied, Ahead, Error(Denied)),
    #(IsDenied, Passed, Error(Denied)),
    #(IsUsed, Ahead, Error(AlreadyUsed)),
    #(IsUsed, Passed, Error(AlreadyUsed)),
    #(IsCancelled, Ahead, Error(Cancelled)),
    #(IsCancelled, Passed, Error(Cancelled)),
  ]
  list.each(rows, fn(row) {
    let #(state, deadline, expected) = row
    let row = stored(state, deadline)
    assert domain.use_once(row, action("t", "mail.send", "{}")) == expected
    // Another action is stale in every state.
    assert domain.use_once(row, action("t", "mail.send", "{ }"))
      == Error(ApprovalStale)
    assert domain.use_once(row, action("t", "mail.read", "{}"))
      == Error(ApprovalStale)
    assert domain.use_once(row, action("t2", "mail.send", "{}"))
      == Error(ApprovalStale)
  })
}

pub fn every_cancel_test() -> Nil {
  let rows = [
    #(IsOpen, Ok(Apply)),
    #(IsApproved, Ok(Apply)),
    #(IsDenied, Error(Denied)),
    #(IsUsed, Error(AlreadyUsed)),
    #(IsCancelled, Ok(AlreadyDone)),
  ]
  list.each(rows, fn(row) {
    let #(state, expected) = row
    list.each([Ahead, Passed], fn(deadline) {
      assert domain.cancel(stored(state, deadline), "t") == expected
      assert domain.cancel(stored(state, deadline), "t2")
        == Error(UnknownRequest)
    })
  })
}

pub fn the_digest_is_stable_test() -> Nil {
  // sha256 of "1:t9:mail.send4:\"é\"": the lengths count bytes.
  assert domain.digest(action("t", "mail.send", "\"é\""))
    == "sha256:154d6fd457d3bfdc433848695885ee201513e4daaa7b5cde6e5d70f1dfdcd7ff"
}

pub fn the_digest_keeps_the_borders_of_its_parts_test() -> Nil {
  let digests =
    [
      action("ab", "c", "d"),
      action("a", "bc", "d"),
      action("a", "b", "cd"),
      action("a", "b1:c", "d"),
      action("a", "b", "c1:d"),
    ]
    |> list.map(domain.digest)
  assert list.unique(digests) == digests
}

pub fn an_action_is_checked_test() -> Nil {
  assert domain.action(turn_id: "", tool: "x", arguments: "{}")
    == Error(Invalid("turn_id"))
  assert domain.action(turn_id: "t", tool: "", arguments: "{}")
    == Error(Invalid("tool"))
  assert domain.action(turn_id: "t", tool: "a tool", arguments: "{}")
    == Error(Invalid("tool"))
  assert domain.action(turn_id: "t", tool: "x", arguments: "")
    == Error(Invalid("arguments"))
  assert domain.action(turn_id: "t", tool: "x", arguments: "a\u{0000}b")
    == Error(Invalid("arguments"))
}

fn request(
  request_id: String,
  approvers: List(String),
  ttl_seconds: Int,
) -> Result(domain.Request, domain.Refusal) {
  domain.request(
    request_id:,
    action: action("t", "x", "{}"),
    approvers:,
    ttl_seconds:,
  )
}

pub fn a_request_is_checked_test() -> Nil {
  assert request("", ["ann"], 60) == Error(Invalid("request_id"))
  assert request(string.repeat("a", 129), ["ann"], 60)
    == Error(Invalid("request_id"))
  assert request("r", [], 60) == Error(Invalid("approvers"))
  assert request("r", ["ann", ""], 60) == Error(Invalid("approvers"))
  assert request("r", ["ann"], 0) == Error(Invalid("ttl_seconds"))
  assert request("r", ["ann"], 604_801) == Error(Invalid("ttl_seconds"))
  let assert Ok(_) = request("r", ["ann"], 1)
  let assert Ok(_) = request("r", ["ann"], 604_800)
  Nil
}

pub fn approvers_are_a_set_test() -> Nil {
  let assert Ok(request) = request("r", ["bob", "ann", "bob"], 60)
  assert domain.approvers(request) == ["ann", "bob"]
}

pub fn a_replay_has_the_same_action_and_approvers_test() -> Nil {
  let assert Ok(same) =
    domain.request(
      request_id: "r",
      action: action("t", "mail.send", "{}"),
      approvers: ["bob", "ann"],
      ttl_seconds: 5,
    )
  assert domain.matches(same, stored(IsUsed, domain.Passed))
  let assert Ok(other_people) =
    domain.request(
      request_id: "r",
      action: action("t", "mail.send", "{}"),
      approvers: ["ann"],
      ttl_seconds: 5,
    )
  assert !domain.matches(other_people, stored(IsOpen, domain.Ahead))
  let assert Ok(other_action) =
    domain.request(
      request_id: "r",
      action: action("t", "mail.send", "[]"),
      approvers: ["ann", "bob"],
      ttl_seconds: 5,
    )
  assert !domain.matches(other_action, stored(IsOpen, domain.Ahead))
}

pub fn an_answer_is_checked_test() -> Nil {
  let answer = fn(request_id, person, action_digest) {
    domain.answer(request_id:, person:, action_digest:, decision: Approve)
  }
  assert answer("", "ann", "d") == Error(Invalid("request_id"))
  assert answer("r", "", "d") == Error(Invalid("person"))
  assert answer("r", "ann", "") == Error(Invalid("action_digest"))
}

pub fn every_state_has_a_text_test() -> Nil {
  assert list.map(
      ["open", "approved", "denied", "used", "cancelled"],
      domain.state_from_text,
    )
    == list.map(states, Ok)
  assert domain.state_from_text("expired")
    == Error(domain.UnknownState("expired"))
}

pub fn a_rule_may_name_a_tool_of_the_browser_test() -> Nil {
  ["open", "read", "click", "type", "screenshot", "sign_in"]
  |> list.each(fn(name) {
    assert approval_rules.is_tool("browser_" <> name)
  })
  assert !approval_rules.is_tool("browser_eval")
  assert !approval_rules.is_tool("browser_*")
}
