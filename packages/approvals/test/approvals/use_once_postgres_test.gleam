//// The use_once slice on a real PostgreSQL.

import approvals
import approvals/db
import gleam/list

fn approved(store: approvals.Store, id: String, turn: String) -> Nil {
  let digest = db.ask(store, id, turn)
  assert db.decide(store, id, "ann", digest, approvals.Approve)
    == Ok(approvals.Done)
  Nil
}

pub fn one_yes_permits_one_run_test() -> Nil {
  use db <- db.with_db
  let store = approvals.postgres(db)
  let id = db.fresh("r")
  let turn = db.fresh("t")
  approved(store, id, turn)
  assert db.use_it(store, id, turn) == Ok(Nil)
  assert db.use_it(store, id, turn) == Error(approvals.AlreadyUsed)
}

pub fn one_of_twenty_runs_is_permitted_test() -> Nil {
  use db <- db.with_db
  let store = approvals.postgres(db)
  let id = db.fresh("r")
  let turn = db.fresh("t")
  approved(store, id, turn)
  let answers = db.at_once(list.repeat(fn() { db.use_it(store, id, turn) }, 20))
  assert list.count(answers, fn(answer) { answer == Ok(Nil) }) == 1
  assert list.count(answers, fn(answer) {
      answer == Error(approvals.AlreadyUsed)
    })
    == 19
  assert db.kinds(db, turn)
    == ["approval.requested", "approval.approved", "approval.used"]
}

pub fn a_changed_action_is_stale_and_consumes_nothing_test() -> Nil {
  use db <- db.with_db
  let store = approvals.postgres(db)
  let id = db.fresh("r")
  let turn = db.fresh("t")
  approved(store, id, turn)
  let use_other = fn(turn_id, tool, arguments) {
    approvals.use_once(store, request_id: id, turn_id:, tool:, arguments:)
  }
  let stale = Error(approvals.ApprovalStale)
  assert use_other(turn, "mail.send", db.arguments <> " ") == stale
  assert use_other(turn, "mail.read", db.arguments) == stale
  assert use_other(db.fresh("t"), "mail.send", db.arguments) == stale
  assert db.use_it(store, id, turn) == Ok(Nil)
  assert db.use_it(store, id, turn) == Error(approvals.AlreadyUsed)
}

pub fn a_yes_ends_at_the_deadline_test() -> Nil {
  use db <- db.with_db
  let store = approvals.postgres(db)
  let id = db.fresh("r")
  let turn = db.fresh("t")
  approved(store, id, turn)
  db.expire(db, id)
  assert db.use_it(store, id, turn) == Error(approvals.Expired)
  assert db.kinds(db, turn) == ["approval.requested", "approval.approved"]
}

pub fn a_deadline_passes_while_the_run_waits_test() -> Nil {
  use db <- db.with_db
  let store = approvals.postgres(db)
  let id = db.fresh("r")
  let turn = db.fresh("t")
  let assert Ok(approvals.Waiting(action_digest: digest)) =
    db.ask_for(store, id, turn, 1)
  assert db.decide(store, id, "ann", digest, approvals.Approve)
    == Ok(approvals.Done)
  assert db.while_held(db, id, fn() { db.use_it(store, id, turn) })
    == Error(approvals.Expired)
}
