//// The decide slice on a real PostgreSQL.

import approvals
import approvals/database
import gleam/list

pub fn a_stranger_does_not_consume_the_request_test() -> Nil {
  use database <- database.with_db
  let store = approvals.postgres(database)
  let id = database.fresh("r")
  let turn = database.fresh("t")
  let digest = database.ask(store, id, turn)
  assert database.decide(store, id, "eve", digest, approvals.Approve)
    == Error(approvals.NotAnApprover)
  assert database.use_it(store, id, turn) == Error(approvals.NotDecided)
  assert database.decide(store, id, "ann", digest, approvals.Approve)
    == Ok(approvals.Done)
  assert database.use_it(store, id, turn) == Ok(Nil)
  assert database.kinds(database, turn)
    == ["approval.requested", "approval.approved", "approval.used"]
}

pub fn a_yes_to_another_action_is_stale_test() -> Nil {
  use database <- database.with_db
  let store = approvals.postgres(database)
  let id = database.fresh("r")
  let turn = database.fresh("t")
  let digest = database.ask(store, id, turn)
  assert database.decide(store, id, "ann", digest <> "0", approvals.Approve)
    == Error(approvals.ApprovalStale)
  assert database.use_it(store, id, turn) == Error(approvals.NotDecided)
}

pub fn a_repeated_answer_is_stored_once_test() -> Nil {
  use database <- database.with_db
  let store = approvals.postgres(database)
  let id = database.fresh("r")
  let turn = database.fresh("t")
  let digest = database.ask(store, id, turn)
  assert database.decide(store, id, "ann", digest, approvals.Deny)
    == Ok(approvals.Done)
  assert database.decide(store, id, "ann", digest, approvals.Deny)
    == Ok(approvals.Repeated)
  assert database.decide(store, id, "ann", digest, approvals.Approve)
    == Error(approvals.AlreadyDecided)
  assert database.decide(store, id, "bob", digest, approvals.Deny)
    == Error(approvals.AlreadyDecided)
  assert database.use_it(store, id, turn) == Error(approvals.Denied)
  assert database.kinds(database, turn)
    == ["approval.requested", "approval.denied"]
}

pub fn the_first_of_two_answers_wins_test() -> Nil {
  use database <- database.with_db
  let store = approvals.postgres(database)
  use _ <- list.each(list.repeat(Nil, 20))
  let id = database.fresh("r")
  let turn = database.fresh("t")
  let digest = database.ask(store, id, turn)
  let answers =
    database.at_once([
      fn() { database.decide(store, id, "ann", digest, approvals.Approve) },
      fn() { database.decide(store, id, "bob", digest, approvals.Deny) },
    ])
  let late = Error(approvals.AlreadyDecided)
  case answers == [Ok(approvals.Done), late] {
    True -> {
      assert database.use_it(store, id, turn) == Ok(Nil)
    }
    False -> {
      assert answers == [late, Ok(approvals.Done)]
      assert database.use_it(store, id, turn) == Error(approvals.Denied)
    }
  }
}

pub fn no_answer_before_the_deadline_is_a_no_test() -> Nil {
  use database <- database.with_db
  let store = approvals.postgres(database)
  let id = database.fresh("r")
  let turn = database.fresh("t")
  let digest = database.ask(store, id, turn)
  database.expire(database, id)
  assert database.decide(store, id, "ann", digest, approvals.Approve)
    == Error(approvals.Expired)
  assert database.decide(store, id, "ann", digest, approvals.Deny)
    == Error(approvals.Expired)
  assert database.use_it(store, id, turn) == Error(approvals.Expired)
  assert database.kinds(database, turn) == ["approval.requested"]
}

pub fn a_deadline_passes_while_the_answer_waits_test() -> Nil {
  use database <- database.with_db
  let store = approvals.postgres(database)
  let id = database.fresh("r")
  let assert Ok(approvals.Waiting(action_digest: digest)) =
    database.ask_for(store, id, database.fresh("t"), 1)
  assert database.while_held(database, id, fn() {
      database.decide(store, id, "ann", digest, approvals.Approve)
    })
    == Error(approvals.Expired)
}

pub fn an_unknown_request_is_typed_test() -> Nil {
  use database <- database.with_db
  let store = approvals.postgres(database)
  let id = database.fresh("r")
  assert database.decide(store, id, "ann", "sha256:1", approvals.Approve)
    == Error(approvals.UnknownRequest)
  assert database.use_it(store, id, "t") == Error(approvals.UnknownRequest)
  assert approvals.cancel(store, request_id: id, turn_id: "t")
    == Error(approvals.UnknownRequest)
}
