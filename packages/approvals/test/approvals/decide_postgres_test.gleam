//// The decide slice on a real PostgreSQL.

import approvals
import approvals/db.{
  ask, ask_for, at_once, decide, expire, fresh, kinds, use_it, while_held,
  with_db,
}
import gleam/list

pub fn a_stranger_does_not_consume_the_request_test() {
  use db <- with_db
  let store = approvals.postgres(db)
  let id = fresh("r")
  let turn = fresh("t")
  let digest = ask(store, id, turn)
  assert decide(store, id, "eve", digest, approvals.Approve)
    == Error(approvals.NotAnApprover)
  assert use_it(store, id, turn) == Error(approvals.NotDecided)
  assert decide(store, id, "ann", digest, approvals.Approve)
    == Ok(approvals.Done)
  assert use_it(store, id, turn) == Ok(Nil)
  assert kinds(db, turn)
    == ["approval.requested", "approval.approved", "approval.used"]
}

pub fn a_yes_to_another_action_is_stale_test() {
  use db <- with_db
  let store = approvals.postgres(db)
  let id = fresh("r")
  let turn = fresh("t")
  let digest = ask(store, id, turn)
  assert decide(store, id, "ann", digest <> "0", approvals.Approve)
    == Error(approvals.ApprovalStale)
  assert use_it(store, id, turn) == Error(approvals.NotDecided)
}

pub fn a_repeated_answer_is_stored_once_test() {
  use db <- with_db
  let store = approvals.postgres(db)
  let id = fresh("r")
  let turn = fresh("t")
  let digest = ask(store, id, turn)
  assert decide(store, id, "ann", digest, approvals.Deny) == Ok(approvals.Done)
  assert decide(store, id, "ann", digest, approvals.Deny)
    == Ok(approvals.Repeated)
  assert decide(store, id, "ann", digest, approvals.Approve)
    == Error(approvals.AlreadyDecided)
  assert decide(store, id, "bob", digest, approvals.Deny)
    == Error(approvals.AlreadyDecided)
  assert use_it(store, id, turn) == Error(approvals.Denied)
  assert kinds(db, turn) == ["approval.requested", "approval.denied"]
}

pub fn the_first_of_two_answers_wins_test() {
  use db <- with_db
  let store = approvals.postgres(db)
  use _ <- list.each(list.repeat(Nil, 20))
  let id = fresh("r")
  let turn = fresh("t")
  let digest = ask(store, id, turn)
  let answers =
    at_once([
      fn() { decide(store, id, "ann", digest, approvals.Approve) },
      fn() { decide(store, id, "bob", digest, approvals.Deny) },
    ])
  let late = Error(approvals.AlreadyDecided)
  case answers == [Ok(approvals.Done), late] {
    True -> {
      assert use_it(store, id, turn) == Ok(Nil)
    }
    False -> {
      assert answers == [late, Ok(approvals.Done)]
      assert use_it(store, id, turn) == Error(approvals.Denied)
    }
  }
}

pub fn no_answer_before_the_deadline_is_a_no_test() {
  use db <- with_db
  let store = approvals.postgres(db)
  let id = fresh("r")
  let turn = fresh("t")
  let digest = ask(store, id, turn)
  expire(db, id)
  assert decide(store, id, "ann", digest, approvals.Approve)
    == Error(approvals.Expired)
  assert decide(store, id, "ann", digest, approvals.Deny)
    == Error(approvals.Expired)
  assert use_it(store, id, turn) == Error(approvals.Expired)
  assert kinds(db, turn) == ["approval.requested"]
}

pub fn a_deadline_passes_while_the_answer_waits_test() {
  use db <- with_db
  let store = approvals.postgres(db)
  let id = fresh("r")
  let assert Ok(approvals.Waiting(action_digest: digest)) =
    ask_for(store, id, fresh("t"), 1)
  assert while_held(db, id, fn() {
      decide(store, id, "ann", digest, approvals.Approve)
    })
    == Error(approvals.Expired)
}

pub fn an_unknown_request_is_typed_test() {
  use db <- with_db
  let store = approvals.postgres(db)
  let id = fresh("r")
  assert decide(store, id, "ann", "sha256:1", approvals.Approve)
    == Error(approvals.UnknownRequest)
  assert use_it(store, id, "t") == Error(approvals.UnknownRequest)
  assert approvals.cancel(store, request_id: id, turn_id: "t")
    == Error(approvals.UnknownRequest)
}
