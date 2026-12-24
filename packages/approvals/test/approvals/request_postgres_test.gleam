//// The request slice on a real PostgreSQL. `DATABASE_URL` must point at a
//// disposable database with every migration applied.

import approvals
import approvals/db
import approvals/db/sql
import audit
import gleam/dict
import gleam/list
import gleam/string
import pog

fn deadline(db: pog.Connection, id: String) -> String {
  let assert Ok(pog.Returned(rows: [row], ..)) = sql.read_deadline(db, id)
  row.deadline
}

pub fn a_repeat_never_moves_the_deadline_test() -> Nil {
  use db <- db.with_db
  let store = approvals.postgres(db)
  let id = db.fresh("r")
  let turn = db.fresh("t")
  let digest = db.ask(store, id, turn)
  let before = deadline(db, id)
  assert db.ask_for(store, id, turn, 604_800)
    == Ok(approvals.Waiting(action_digest: digest))
  assert deadline(db, id) == before
  assert db.kinds(db, turn) == ["approval.requested"]
  // The answer is the same after the deadline, and the deadline stays.
  db.expire(db, id)
  assert db.ask_for(store, id, turn, 600)
    == Ok(approvals.Waiting(action_digest: digest))
  assert db.decide(store, id, "ann", digest, approvals.Approve)
    == Error(approvals.Expired)
}

pub fn equal_requests_at_once_are_one_question_test() -> Nil {
  use db <- db.with_db
  let store = approvals.postgres(db)
  let id = db.fresh("r")
  let turn = db.fresh("t")
  let answers =
    db.at_once(list.repeat(fn() { db.ask_for(store, id, turn, 600) }, 20))
  let assert [Ok(approvals.Waiting(_)) as first, ..] = answers
  assert list.unique(answers) == [first]
  assert db.kinds(db, turn) == ["approval.requested"]
}

pub fn different_requests_at_once_do_not_share_an_id_test() -> Nil {
  use db <- db.with_db
  let store = approvals.postgres(db)
  let id = db.fresh("r")
  let first = db.fresh("t")
  let second = db.fresh("t")
  let answers =
    db.at_once([
      fn() { db.ask_for(store, id, first, 600) },
      fn() { db.ask_for(store, id, second, 600) },
    ])
  assert list.count(answers, fn(answer) {
      answer == Error(approvals.RequestIdReused)
    })
    == 1
  assert list.append(db.kinds(db, first), db.kinds(db, second))
    == ["approval.requested"]
}

pub fn another_question_needs_another_id_test() -> Nil {
  use db <- db.with_db
  let store = approvals.postgres(db)
  let id = db.fresh("r")
  let turn = db.fresh("t")
  let digest = db.ask(store, id, turn)
  let again = fn(turn_id, tool, arguments, approvers) {
    approvals.request(
      store,
      mode: approvals.AlwaysAsk,
      request_id: id,
      turn_id:,
      tool:,
      arguments:,
      approvers:,
      ttl_seconds: 600,
    )
  }
  let reused = Error(approvals.RequestIdReused)
  assert again(turn, "mail.send", db.arguments, ["bob", "ann", "bob"])
    == Ok(approvals.Waiting(action_digest: digest))
  assert again(db.fresh("t"), "mail.send", db.arguments, ["ann", "bob"])
    == reused
  assert again(turn, "mail.read", db.arguments, ["ann", "bob"]) == reused
  assert again(turn, "mail.send", db.arguments <> " ", ["ann", "bob"]) == reused
  assert again(turn, "mail.send", db.arguments, ["ann"]) == reused
  assert again(turn, "mail.send", db.arguments, ["ann", "bob", "eve"]) == reused
  assert db.kinds(db, turn) == ["approval.requested"]
}

pub fn the_journal_is_ordered_and_has_no_arguments_test() -> Nil {
  use db <- db.with_db
  let store = approvals.postgres(db)
  let turn = db.fresh("t")
  let used = db.fresh("r")
  let digest = db.ask(store, used, turn)
  assert db.decide(store, used, "ann", digest, approvals.Approve)
    == Ok(approvals.Done)
  assert db.use_it(store, used, turn) == Ok(Nil)
  let denied = db.fresh("r")
  assert db.ask(store, denied, turn) == digest
  assert db.decide(store, denied, "bob", digest, approvals.Deny)
    == Ok(approvals.Done)
  let cancelled = db.fresh("r")
  assert db.ask(store, cancelled, turn) == digest
  assert approvals.cancel(store, request_id: cancelled, turn_id: turn)
    == Ok(approvals.Done)

  let facts = fn(id, person) {
    dict.from_list([
      #("request_id", audit.Code(id)),
      #("tool", audit.Code("mail.send")),
      #("action_digest", audit.Code(digest)),
      ..list.map(person, fn(person) { #("person", audit.Code(person)) })
    ])
  }
  let events = db.events(db, turn)
  assert list.map(events, fn(event) { #(event.kind, event.facts) })
    == [
      #("approval.requested", facts(used, [])),
      #("approval.approved", facts(used, ["ann"])),
      #("approval.used", facts(used, ["ann"])),
      #("approval.requested", facts(denied, [])),
      #("approval.denied", facts(denied, ["bob"])),
      #("approval.requested", facts(cancelled, [])),
      #("approval.cancelled", facts(cancelled, [])),
    ]
  assert !string.contains(string.inspect(events), "secret")
}

pub fn the_table_refuses_a_broken_row_test() -> Nil {
  use db <- db.with_db
  let store = approvals.postgres(db)
  let id = db.fresh("r")
  let digest = db.ask(store, id, db.fresh("t"))
  let refused_by = fn(result: Result(pog.Returned(Nil), pog.QueryError)) {
    let assert Error(pog.ConstraintViolated(constraint:, ..)) = result
    constraint
  }
  assert refused_by(sql.force_decision(db, id, "approved", "eve"))
    == "request_decided_by_approver"
  assert refused_by(sql.force_decision(db, id, "open", "ann"))
    == "request_state_matches_decision"
  assert refused_by(sql.force_state(db, id, "approved"))
    == "request_state_matches_decision"
  assert refused_by(sql.force_state(db, id, "used"))
    == "request_state_matches_decision"
  assert refused_by(sql.force_state(db, id, "expired")) == "request_state_check"
  assert refused_by(sql.force_approvers(db, id, [])) == "request_has_approvers"
  assert refused_by(sql.force_deadline_before_creation(db, id))
    == "request_expires_after_creation"
  // The refused writes left the question as it was.
  assert db.decide(store, id, "ann", digest, approvals.Approve)
    == Ok(approvals.Done)
}
