//// The cancel slice on a real PostgreSQL.

import approvals
import approvals/db
import gleam/list

fn cancel(
  store: approvals.Store,
  id: String,
  turn: String,
) -> Result(approvals.Outcome, approvals.Refusal) {
  approvals.cancel(store, request_id: id, turn_id: turn)
}

pub fn a_cancelled_request_permits_nothing_test() -> Nil {
  use db <- db.with_db
  let store = approvals.postgres(db)
  let id = db.fresh("r")
  let turn = db.fresh("t")
  let digest = db.ask(store, id, turn)
  assert cancel(store, id, turn) == Ok(approvals.Done)
  assert cancel(store, id, turn) == Ok(approvals.Repeated)
  assert db.decide(store, id, "ann", digest, approvals.Approve)
    == Error(approvals.Cancelled)
  assert db.use_it(store, id, turn) == Error(approvals.Cancelled)
  assert db.kinds(db, turn) == ["approval.requested", "approval.cancelled"]
}

pub fn a_yes_is_taken_back_also_after_the_deadline_test() -> Nil {
  use db <- db.with_db
  let store = approvals.postgres(db)
  let id = db.fresh("r")
  let turn = db.fresh("t")
  let digest = db.ask(store, id, turn)
  assert db.decide(store, id, "ann", digest, approvals.Approve)
    == Ok(approvals.Done)
  db.expire(db, id)
  assert cancel(store, id, turn) == Ok(approvals.Done)
  assert db.use_it(store, id, turn) == Error(approvals.Cancelled)
}

pub fn a_finished_request_is_not_cancelled_test() -> Nil {
  use db <- db.with_db
  let store = approvals.postgres(db)
  let turn = db.fresh("t")
  let used = db.fresh("r")
  let digest = db.ask(store, used, turn)
  assert db.decide(store, used, "ann", digest, approvals.Approve)
    == Ok(approvals.Done)
  assert db.use_it(store, used, turn) == Ok(Nil)
  assert cancel(store, used, turn) == Error(approvals.AlreadyUsed)
  let denied = db.fresh("r")
  assert db.ask(store, denied, turn) == digest
  assert db.decide(store, denied, "ann", digest, approvals.Deny)
    == Ok(approvals.Done)
  assert cancel(store, denied, turn) == Error(approvals.Denied)
}

pub fn another_turn_cannot_cancel_test() -> Nil {
  use db <- db.with_db
  let store = approvals.postgres(db)
  let id = db.fresh("r")
  let turn = db.fresh("t")
  let digest = db.ask(store, id, turn)
  assert cancel(store, id, db.fresh("t")) == Error(approvals.UnknownRequest)
  assert db.decide(store, id, "ann", digest, approvals.Approve)
    == Ok(approvals.Done)
}

pub fn a_yes_and_a_cancel_at_once_agree_test() -> Nil {
  use db <- db.with_db
  let store = approvals.postgres(db)
  use _ <- list.each(list.repeat(Nil, 20))
  let id = db.fresh("r")
  let turn = db.fresh("t")
  let digest = db.ask(store, id, turn)
  let answers =
    db.at_once([
      fn() { db.decide(store, id, "ann", digest, approvals.Approve) },
      fn() { cancel(store, id, turn) },
    ])
  // A yes that came first is taken back, so the cancel always succeeds.
  case answers == [Ok(approvals.Done), Ok(approvals.Done)] {
    True -> {
      assert db.kinds(db, turn)
        == ["approval.requested", "approval.approved", "approval.cancelled"]
    }
    False -> {
      assert answers == [Error(approvals.Cancelled), Ok(approvals.Done)]
      assert db.kinds(db, turn) == ["approval.requested", "approval.cancelled"]
    }
  }
  assert db.use_it(store, id, turn) == Error(approvals.Cancelled)
}

pub fn a_run_and_a_cancel_at_once_agree_test() -> Nil {
  use db <- db.with_db
  let store = approvals.postgres(db)
  use _ <- list.each(list.repeat(Nil, 20))
  let id = db.fresh("r")
  let turn = db.fresh("t")
  let digest = db.ask(store, id, turn)
  assert db.decide(store, id, "ann", digest, approvals.Approve)
    == Ok(approvals.Done)
  let assert [run, cancelled] =
    db.at_once([
      fn() { db.use_it(store, id, turn) },
      fn() { cancel(store, id, turn) |> as_nil },
    ])
  case run {
    Ok(Nil) -> {
      assert cancelled == Error(approvals.AlreadyUsed)
    }
    Error(refusal) -> {
      assert refusal == approvals.Cancelled
      assert cancelled == Ok(Nil)
    }
  }
}

fn as_nil(
  result: Result(approvals.Outcome, approvals.Refusal),
) -> Result(Nil, approvals.Refusal) {
  case result {
    Ok(approvals.Done) -> Ok(Nil)
    Ok(approvals.Repeated) -> panic as "nobody cancelled before"
    Error(refusal) -> Error(refusal)
  }
}
