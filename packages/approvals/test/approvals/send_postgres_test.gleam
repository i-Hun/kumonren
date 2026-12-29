//// The send record on a real PostgreSQL: one yes writes one record, inside the
//// transaction of the caller.

import approvals
import approvals/database
import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import gleam/order
import gleam/string
import pog

fn yes(database: pog.Connection, id: String, turn: String) -> Nil {
  let store = approvals.postgres(database)
  let digest = database.ask(store, id, turn)
  let assert Ok(approvals.Done) =
    pog.transaction(database, fn(transaction) {
      approvals.decide_in(transaction, id, "ann", digest, approvals.Approve)
    })
  Nil
}

fn use_in(
  database: pog.Connection,
  id: String,
  turn: String,
  call: String,
) -> Result(Nil, approvals.Refusal) {
  case
    pog.transaction(database, fn(transaction) {
      approvals.use_for_send(
        transaction,
        id,
        turn,
        call,
        "mail.send",
        database.arguments,
      )
    })
  {
    Ok(Nil) -> Ok(Nil)
    Error(pog.TransactionRolledBack(refusal)) -> Error(refusal)
    Error(pog.TransactionQueryError(_)) -> Error(approvals.TryAgain)
  }
}

pub fn one_yes_writes_one_record_test() -> Nil {
  use database <- database.with_db
  let #(id, turn) = #(database.fresh("send"), database.fresh("turn"))
  yes(database, id, turn)
  assert approvals.find_send(database, turn, "c1") == Ok(None)
  let jobs = list.repeat(fn() { use_in(database, id, turn, "c1") }, 20)
  let answers = database.at_once(jobs)
  assert list.count(answers, fn(answer) { answer == Ok(Nil) }) == 1
  assert approvals.find_send(database, turn, "c1")
    == Ok(Some(approvals.Send(request_id: id, result: None)))
  assert approvals.store_result(database, turn, "c1", "ok") == Ok(Nil)
  assert approvals.find_send(database, turn, "c1")
    == Ok(Some(approvals.Send(request_id: id, result: Some("ok"))))
}

pub fn a_rolled_back_transaction_keeps_the_yes_test() -> Nil {
  use database <- database.with_db
  let #(id, turn) = #(database.fresh("send"), database.fresh("turn"))
  yes(database, id, turn)
  let assert Error(_) =
    pog.transaction(database, fn(transaction) {
      let assert Ok(Nil) =
        approvals.use_for_send(
          transaction,
          id,
          turn,
          "c1",
          "mail.send",
          database.arguments,
        )
      Error(Nil)
    })
  assert approvals.find_send(database, turn, "c1") == Ok(None)
  assert use_in(database, id, turn, "c1") == Ok(Nil)
}

pub fn a_question_is_read_and_an_unknown_send_is_remembered_test() -> Nil {
  use database <- database.with_db
  let #(id, turn) = #(database.fresh("send"), database.fresh("turn"))
  let digest = database.ask(approvals.postgres(database), id, turn)
  let assert Ok(Some(question)) = approvals.open_question(database, turn)
  assert question.request_id == id
  assert question.action_digest == digest
  assert question.arguments == database.arguments
  assert question.state == approvals.Open
  let assert Ok(approvals.Done) =
    database.decide(
      approvals.postgres(database),
      id,
      "ann",
      digest,
      approvals.Approve,
    )
  assert approvals.open_question(database, turn) == Ok(None)
  assert use_in(database, id, turn, "c1") == Ok(Nil)
  let unknown = fn(tools, id) {
    approvals.earlier_unknown(database, turn, tools, id)
  }
  assert unknown(["mail.send"], "other") == Ok(True)
  assert unknown(["crm/drop", "mail.send"], "other") == Ok(True)
  assert unknown(["crm/drop"], "other") == Ok(False)
  assert unknown(["mail.send"], id) == Ok(False)
  assert approvals.store_result(database, turn, "c1", "ok") == Ok(Nil)
  assert unknown(["mail.send"], "other") == Ok(False)
}

pub fn a_deadline_that_passed_is_lapsed_test() -> Nil {
  use database <- database.with_db
  let #(id, turn) = #(database.fresh("send"), database.fresh("turn"))
  let _ = database.ask(approvals.postgres(database), id, turn)
  database.expire(database, id)
  let assert Ok(Some(question)) = approvals.find_question(database, id)
  assert question.state == approvals.Lapsed
  assert approvals.open_question(database, turn) == Ok(None)
  assert use_in(database, id, turn, "c1") == Error(approvals.Expired)
}

fn use_list(
  database: pog.Connection,
  id: String,
  turn: String,
  calls: List(#(String, String, String)),
) -> Result(Nil, approvals.Refusal) {
  case
    pog.transaction(database, fn(transaction) {
      approvals.use_for_list(
        transaction,
        id,
        turn,
        "mail.send",
        database.arguments,
        calls,
      )
    })
  {
    Ok(Nil) -> Ok(Nil)
    Error(pog.TransactionRolledBack(refusal)) -> Error(refusal)
    Error(pog.TransactionQueryError(_)) -> Error(approvals.TryAgain)
  }
}

pub fn one_yes_for_a_list_lets_each_call_go_once_test() -> Nil {
  use database <- database.with_db
  let #(id, turn) = #(database.fresh("list"), database.fresh("turn"))
  let #(first, second) = #(id <> ":1", id <> ":2")
  let calls = [
    #(first, "mail.send", database.arguments),
    #(second, "crm/drop", "{\"id\":7}"),
  ]
  let _ = database.ask(approvals.postgres(database), id, turn)
  // Before the yes there is nothing to use.
  assert use_list(database, id, turn, calls) == Error(approvals.NotDecided)
  assert approvals.find_question(database, first) == Ok(None)
  let assert Ok(Some(question)) = approvals.find_question(database, id)
  let assert Ok(approvals.Done) =
    database.decide(
      approvals.postgres(database),
      id,
      "ann",
      question.action_digest,
      approvals.Approve,
    )
  let answers =
    database.at_once(list.repeat(
      fn() { use_list(database, id, turn, calls) },
      10,
    ))
  assert list.count(answers, fn(answer) { answer == Ok(Nil) }) == 1
  let assert Ok(Some(allowed)) = approvals.find_question(database, second)
  assert allowed.state == approvals.Approved
  assert allowed.tool == "crm/drop"
  // The answer may have come in the last minute, and a long list takes time.
  assert string.compare(allowed.expires_at, question.expires_at) == order.Gt
  // Nobody is asked again, and each call takes its own yes, once.
  assert approvals.open_question(database, turn) == Ok(None)
  assert use_in(database, second, turn, "c2") == Error(approvals.ApprovalStale)
  assert use_in(database, first, turn, "c1") == Ok(Nil)
  assert use_in(database, first, turn, "c1") == Error(approvals.AlreadyUsed)
  assert approvals.find_send(database, turn, "c1")
    == Ok(Some(approvals.Send(request_id: first, result: None)))
}

pub fn a_list_with_a_bad_call_uses_no_yes_test() -> Nil {
  use database <- database.with_db
  let #(id, turn) = #(database.fresh("list"), database.fresh("turn"))
  yes(database, id, turn)
  let calls = [
    #(id <> ":1", "mail.send", database.arguments),
    #(id <> ":2", "mail send", database.arguments),
  ]
  assert use_list(database, id, turn, calls) == Error(approvals.Invalid("tool"))
  assert approvals.find_question(database, id <> ":1") == Ok(None)
  assert use_in(database, id, turn, "c1") == Ok(Nil)
}

/// The calls of a plan get their yes one after another.
pub fn a_call_of_a_plan_gets_a_yes_of_its_own_test() -> Nil {
  use database <- database.with_db
  let #(id, turn) = #(database.fresh("plan"), database.fresh("turn"))
  let call = #(id <> ":1", "mail.send", database.arguments)
  let allow = fn(turn, call) {
    approvals.allow_step(database, id, turn, call, human_only: False)
  }
  yes(database, id, turn)
  // The yes for the plan is not used up yet.
  assert allow(turn, call) == Ok(Nil)
  assert approvals.find_question(database, id <> ":1") == Ok(None)
  assert use_list(database, id, turn, []) == Ok(Nil)
  assert allow(database.fresh("turn"), call) == Ok(Nil)
  assert approvals.find_question(database, id <> ":1") == Ok(None)
  assert allow(turn, call) == Ok(Nil)
  assert use_in(database, id <> ":1", turn, "c1") == Ok(Nil)
  // A repeat gives no second yes, and other arguments none either.
  assert allow(turn, call) == Ok(Nil)
  assert use_in(database, id <> ":1", turn, "c1")
    == Error(approvals.AlreadyUsed)
  assert allow(turn, #(id <> ":1", "mail.send", "{}")) == Ok(Nil)
  assert use_in(database, id <> ":1", turn, "c1")
    == Error(approvals.AlreadyUsed)
  assert allow(turn, #(id <> ":2", "mail send", "{}"))
    == Error(approvals.Invalid("tool"))
}

pub fn an_old_yes_for_a_plan_gives_none_test() -> Nil {
  use database <- database.with_db
  let #(id, turn) = #(database.fresh("plan"), database.fresh("turn"))
  let store = approvals.postgres(database)
  let assert Ok(approvals.Waiting(digest)) =
    database.ask_for(store, id, turn, 1)
  let assert Ok(approvals.Done) =
    database.decide(store, id, "ann", digest, approvals.Approve)
  assert use_list(database, id, turn, []) == Ok(Nil)
  process.sleep(1100)
  assert approvals.allow_step(
      database,
      id,
      turn,
      #(id <> ":1", "a/b", "{}"),
      human_only: False,
    )
    == Ok(Nil)
  assert approvals.find_question(database, id <> ":1") == Ok(None)
}
