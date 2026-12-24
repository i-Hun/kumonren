//// The decide slice on a real PostgreSQL.

import approvals
import approvals/db
import gleam/list

pub fn a_stranger_does_not_consume_the_request_test() -> Nil {
  use db <- db.with_db
  let store = approvals.postgres(db)
  let id = db.fresh("r")
  let turn = db.fresh("t")
  let digest = db.ask(store, id, turn)
  assert db.decide(store, id, "eve", digest, approvals.Approve)
    == Error(approvals.NotAnApprover)
  assert db.use_it(store, id, turn) == Error(approvals.NotDecided)
  assert db.decide(store, id, "ann", digest, approvals.Approve)
    == Ok(approvals.Done)
  assert db.use_it(store, id, turn) == Ok(Nil)
  assert db.kinds(db, turn)
    == ["approval.requested", "approval.approved", "approval.used"]
}

pub fn a_yes_to_another_action_is_stale_test() -> Nil {
  use db <- db.with_db
  let store = approvals.postgres(db)
  let id = db.fresh("r")
  let turn = db.fresh("t")
  let digest = db.ask(store, id, turn)
  assert db.decide(store, id, "ann", digest <> "0", approvals.Approve)
    == Error(approvals.ApprovalStale)
  assert db.use_it(store, id, turn) == Error(approvals.NotDecided)
}

pub fn a_repeated_answer_is_stored_once_test() -> Nil {
  use db <- db.with_db
  let store = approvals.postgres(db)
  let id = db.fresh("r")
  let turn = db.fresh("t")
  let digest = db.ask(store, id, turn)
  assert db.decide(store, id, "ann", digest, approvals.Deny)
    == Ok(approvals.Done)
  assert db.decide(store, id, "ann", digest, approvals.Deny)
    == Ok(approvals.Repeated)
  assert db.decide(store, id, "ann", digest, approvals.Approve)
    == Error(approvals.AlreadyDecided)
  assert db.decide(store, id, "bob", digest, approvals.Deny)
    == Error(approvals.AlreadyDecided)
  assert db.use_it(store, id, turn) == Error(approvals.Denied)
  assert db.kinds(db, turn) == ["approval.requested", "approval.denied"]
}

pub fn the_first_of_two_answers_wins_test() -> Nil {
  use db <- db.with_db
  let store = approvals.postgres(db)
  use _ <- list.each(list.repeat(Nil, 20))
  let id = db.fresh("r")
  let turn = db.fresh("t")
  let digest = db.ask(store, id, turn)
  let answers =
    db.at_once([
      fn() { db.decide(store, id, "ann", digest, approvals.Approve) },
      fn() { db.decide(store, id, "bob", digest, approvals.Deny) },
    ])
  let late = Error(approvals.AlreadyDecided)
  case answers == [Ok(approvals.Done), late] {
    True -> {
      assert db.use_it(store, id, turn) == Ok(Nil)
    }
    False -> {
      assert answers == [late, Ok(approvals.Done)]
      assert db.use_it(store, id, turn) == Error(approvals.Denied)
    }
  }
}

pub fn no_answer_before_the_deadline_is_a_no_test() -> Nil {
  use db <- db.with_db
  let store = approvals.postgres(db)
  let id = db.fresh("r")
  let turn = db.fresh("t")
  let digest = db.ask(store, id, turn)
  db.expire(db, id)
  assert db.decide(store, id, "ann", digest, approvals.Approve)
    == Error(approvals.Expired)
  assert db.decide(store, id, "ann", digest, approvals.Deny)
    == Error(approvals.Expired)
  assert db.use_it(store, id, turn) == Error(approvals.Expired)
  assert db.kinds(db, turn) == ["approval.requested"]
}

pub fn a_deadline_passes_while_the_answer_waits_test() -> Nil {
  use db <- db.with_db
  let store = approvals.postgres(db)
  let id = db.fresh("r")
  let assert Ok(approvals.Waiting(action_digest: digest)) =
    db.ask_for(store, id, db.fresh("t"), 1)
  assert db.while_held(db, id, fn() {
      db.decide(store, id, "ann", digest, approvals.Approve)
    })
    == Error(approvals.Expired)
}

pub fn an_unknown_request_is_typed_test() -> Nil {
  use db <- db.with_db
  let store = approvals.postgres(db)
  let id = db.fresh("r")
  assert db.decide(store, id, "ann", "sha256:1", approvals.Approve)
    == Error(approvals.UnknownRequest)
  assert db.use_it(store, id, "t") == Error(approvals.UnknownRequest)
  assert approvals.cancel(store, request_id: id, turn_id: "t")
    == Error(approvals.UnknownRequest)
}
