//// The use_once slice on a real PostgreSQL.

import approval_batches
import approvals
import approvals/database
import gleam/list

fn approved(store: approvals.Store, id: String, turn: String) -> Nil {
  let digest = database.ask(store, id, turn)
  assert database.decide(store, id, "ann", digest, approvals.Approve)
    == Ok(approvals.Done)
  Nil
}

pub fn one_yes_permits_one_run_test() -> Nil {
  use database <- database.with_db
  let store = approvals.postgres(database)
  let id = database.fresh("r")
  let turn = database.fresh("t")
  approved(store, id, turn)
  assert approval_batches.used(database, [id]) == Ok([])
  assert database.use_it(store, id, turn) == Ok(Nil)
  assert approval_batches.used(database, [id, "none"]) == Ok([id])
  assert database.use_it(store, id, turn) == Error(approvals.AlreadyUsed)
}

pub fn one_of_twenty_runs_is_permitted_test() -> Nil {
  use database <- database.with_db
  let store = approvals.postgres(database)
  let id = database.fresh("r")
  let turn = database.fresh("t")
  approved(store, id, turn)
  let answers =
    database.at_once(list.repeat(fn() { database.use_it(store, id, turn) }, 20))
  assert list.count(answers, fn(answer) { answer == Ok(Nil) }) == 1
  assert list.count(answers, fn(answer) {
      answer == Error(approvals.AlreadyUsed)
    })
    == 19
  assert database.kinds(database, turn)
    == ["approval.requested", "approval.approved", "approval.used"]
}

pub fn a_changed_action_is_stale_and_consumes_nothing_test() -> Nil {
  use database <- database.with_db
  let store = approvals.postgres(database)
  let id = database.fresh("r")
  let turn = database.fresh("t")
  approved(store, id, turn)
  let use_other = fn(turn_id, tool, arguments) {
    approvals.use_once(store, request_id: id, turn_id:, tool:, arguments:)
  }
  let stale = Error(approvals.ApprovalStale)
  assert use_other(turn, "mail.send", database.arguments <> " ") == stale
  assert use_other(turn, "mail.read", database.arguments) == stale
  assert use_other(database.fresh("t"), "mail.send", database.arguments)
    == stale
  assert database.use_it(store, id, turn) == Ok(Nil)
  assert database.use_it(store, id, turn) == Error(approvals.AlreadyUsed)
}

pub fn a_yes_ends_at_the_deadline_test() -> Nil {
  use database <- database.with_db
  let store = approvals.postgres(database)
  let id = database.fresh("r")
  let turn = database.fresh("t")
  approved(store, id, turn)
  database.expire(database, id)
  assert database.use_it(store, id, turn) == Error(approvals.Expired)
  assert database.kinds(database, turn)
    == ["approval.requested", "approval.approved"]
}

pub fn a_deadline_passes_while_the_run_waits_test() -> Nil {
  use database <- database.with_db
  let store = approvals.postgres(database)
  let id = database.fresh("r")
  let turn = database.fresh("t")
  let assert Ok(approvals.Waiting(action_digest: digest)) =
    database.ask_for(store, id, turn, 1)
  assert database.decide(store, id, "ann", digest, approvals.Approve)
    == Ok(approvals.Done)
  assert database.while_held(database, id, fn() {
      database.use_it(store, id, turn)
    })
    == Error(approvals.Expired)
}
