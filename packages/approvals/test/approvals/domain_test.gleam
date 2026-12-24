//// Every transition and every input rule, without a database.

import approvals/domain.{
  AlreadyDecided, AlreadyDone, AlreadyUsed, Apply, ApprovalStale, Approve,
  Cancelled, Denied, Deny, Expired, Invalid, IsApproved, IsCancelled, IsDenied,
  IsOpen, IsUsed, NotAnApprover, NotDecided, UnknownRequest,
}
import gleam/list
import gleam/option.{None, Some}
import gleam/string

const states = [IsOpen, IsApproved, IsDenied, IsUsed, IsCancelled]

fn action(turn_id: String, tool: String, arguments: String) -> domain.Action {
  let assert Ok(action) = domain.action(turn_id:, tool:, arguments:)
  action
}

fn stored(state: domain.State, expired: Bool) -> domain.Stored {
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
    expired:,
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
    #(IsOpen, False, "ann", Approve, Ok(Apply)),
    #(IsOpen, False, "ann", Deny, Ok(Apply)),
    #(IsOpen, True, "ann", Approve, Error(Expired)),
    #(IsOpen, True, "ann", Deny, Error(Expired)),
    #(IsApproved, False, "ann", Approve, Ok(AlreadyDone)),
    #(IsApproved, False, "ann", Deny, Error(AlreadyDecided)),
    #(IsApproved, False, "bob", Approve, Error(AlreadyDecided)),
    #(IsApproved, False, "bob", Deny, Error(AlreadyDecided)),
    #(IsApproved, True, "ann", Approve, Error(Expired)),
    #(IsApproved, True, "bob", Deny, Error(Expired)),
    #(IsDenied, False, "ann", Deny, Ok(AlreadyDone)),
    #(IsDenied, False, "ann", Approve, Error(AlreadyDecided)),
    #(IsDenied, False, "bob", Deny, Error(AlreadyDecided)),
    #(IsDenied, True, "ann", Deny, Ok(AlreadyDone)),
    #(IsDenied, True, "ann", Approve, Error(AlreadyDecided)),
    #(IsUsed, False, "ann", Approve, Error(AlreadyUsed)),
    #(IsUsed, True, "ann", Deny, Error(AlreadyUsed)),
    #(IsCancelled, False, "ann", Approve, Error(Cancelled)),
    #(IsCancelled, True, "ann", Deny, Error(Cancelled)),
  ]
  list.each(rows, fn(row) {
    let #(state, expired, person, decision, expected) = row
    assert domain.decide(stored(state, expired), answer(person, "{}", decision))
      == expected
  })
}

pub fn a_stranger_is_refused_before_any_other_check_test() -> Nil {
  use state <- list.each(states)
  use expired <- list.each([False, True])
  assert domain.decide(stored(state, expired), answer("eve", "[]", Approve))
    == Error(NotAnApprover)
}

pub fn a_decision_on_another_action_is_stale_in_every_state_test() -> Nil {
  use state <- list.each(states)
  use expired <- list.each([False, True])
  assert domain.decide(stored(state, expired), answer("ann", "[]", Approve))
    == Error(ApprovalStale)
}

pub fn every_use_test() -> Nil {
  let rows = [
    #(IsOpen, False, Error(NotDecided)),
    #(IsOpen, True, Error(Expired)),
    #(IsApproved, False, Ok(Nil)),
    #(IsApproved, True, Error(Expired)),
    #(IsDenied, False, Error(Denied)),
    #(IsDenied, True, Error(Denied)),
    #(IsUsed, False, Error(AlreadyUsed)),
    #(IsUsed, True, Error(AlreadyUsed)),
    #(IsCancelled, False, Error(Cancelled)),
    #(IsCancelled, True, Error(Cancelled)),
  ]
  list.each(rows, fn(row) {
    let #(state, expired, expected) = row
    let row = stored(state, expired)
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
    list.each([False, True], fn(expired) {
      assert domain.cancel(stored(state, expired), "t") == expected
      assert domain.cancel(stored(state, expired), "t2")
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
  assert domain.matches(same, stored(IsUsed, True))
  let assert Ok(other_people) =
    domain.request(
      request_id: "r",
      action: action("t", "mail.send", "{}"),
      approvers: ["ann"],
      ttl_seconds: 5,
    )
  assert !domain.matches(other_people, stored(IsOpen, False))
  let assert Ok(other_action) =
    domain.request(
      request_id: "r",
      action: action("t", "mail.send", "[]"),
      approvers: ["ann", "bob"],
      ttl_seconds: 5,
    )
  assert !domain.matches(other_action, stored(IsOpen, False))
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
