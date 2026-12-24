//// The send record on a real PostgreSQL: one yes writes one record, inside the
//// transaction of the caller.

import approvals
import approvals/db
import gleam/list
import gleam/option.{None, Some}
import pog

fn yes(db: pog.Connection, id: String, turn: String) -> Nil {
  let store = approvals.postgres(db)
  let digest = db.ask(store, id, turn)
  let assert Ok(approvals.Done) =
    pog.transaction(db, fn(tx) {
      approvals.decide_in(tx, id, "ann", digest, approvals.Approve)
    })
  Nil
}

fn use_in(
  db: pog.Connection,
  id: String,
  turn: String,
  call: String,
) -> Result(Nil, approvals.Refusal) {
  case
    pog.transaction(db, fn(tx) {
      approvals.use_for_send(tx, id, turn, call, "mail.send", db.arguments)
    })
  {
    Ok(Nil) -> Ok(Nil)
    Error(pog.TransactionRolledBack(refusal)) -> Error(refusal)
    Error(pog.TransactionQueryError(_)) -> Error(approvals.TryAgain)
  }
}

pub fn one_yes_writes_one_record_test() -> Nil {
  use db <- db.with_db
  let #(id, turn) = #(db.fresh("send"), db.fresh("turn"))
  yes(db, id, turn)
  assert approvals.find_send(db, turn, "c1") == Ok(None)
  let jobs = list.repeat(fn() { use_in(db, id, turn, "c1") }, 20)
  let answers = db.at_once(jobs)
  assert list.count(answers, fn(answer) { answer == Ok(Nil) }) == 1
  assert approvals.find_send(db, turn, "c1")
    == Ok(Some(approvals.Send(result: None)))
  assert approvals.store_result(db, turn, "c1", "ok") == Ok(Nil)
  assert approvals.find_send(db, turn, "c1")
    == Ok(Some(approvals.Send(result: Some("ok"))))
}

pub fn a_rolled_back_transaction_keeps_the_yes_test() -> Nil {
  use db <- db.with_db
  let #(id, turn) = #(db.fresh("send"), db.fresh("turn"))
  yes(db, id, turn)
  let assert Error(_) =
    pog.transaction(db, fn(tx) {
      let assert Ok(Nil) =
        approvals.use_for_send(tx, id, turn, "c1", "mail.send", db.arguments)
      Error(Nil)
    })
  assert approvals.find_send(db, turn, "c1") == Ok(None)
  assert use_in(db, id, turn, "c1") == Ok(Nil)
}

pub fn a_question_is_read_and_an_unknown_send_is_remembered_test() -> Nil {
  use db <- db.with_db
  let #(id, turn) = #(db.fresh("send"), db.fresh("turn"))
  let digest = db.ask(approvals.postgres(db), id, turn)
  let assert Ok(Some(question)) = approvals.open_question(db, turn)
  assert question.request_id == id
  assert question.action_digest == digest
  assert question.arguments == db.arguments
  assert question.state == approvals.Open
  let assert Ok(approvals.Done) =
    db.decide(approvals.postgres(db), id, "ann", digest, approvals.Approve)
  assert approvals.open_question(db, turn) == Ok(None)
  assert use_in(db, id, turn, "c1") == Ok(Nil)
  assert approvals.earlier_unknown(db, turn, "mail.send", "other") == Ok(True)
  assert approvals.earlier_unknown(db, turn, "mail.send", id) == Ok(False)
  assert approvals.store_result(db, turn, "c1", "ok") == Ok(Nil)
  assert approvals.earlier_unknown(db, turn, "mail.send", "other") == Ok(False)
}

pub fn a_deadline_that_passed_is_lapsed_test() -> Nil {
  use db <- db.with_db
  let #(id, turn) = #(db.fresh("send"), db.fresh("turn"))
  let _ = db.ask(approvals.postgres(db), id, turn)
  db.expire(db, id)
  let assert Ok(Some(question)) = approvals.find_question(db, id)
  assert question.state == approvals.Lapsed
  assert approvals.open_question(db, turn) == Ok(None)
  assert use_in(db, id, turn, "c1") == Error(approvals.Expired)
}
