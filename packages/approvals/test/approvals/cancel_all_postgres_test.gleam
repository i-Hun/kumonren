//// Cancelling every unused question of a restored database.

import approvals
import approvals/action_log
import approvals/db
import audit
import gleam/option.{None}

pub fn no_open_or_approved_question_permits_anything_test() -> Nil {
  use db <- db.with_db
  let store = approvals.postgres(db)
  let #(open, approved, used) = #(db.fresh("r"), db.fresh("r"), db.fresh("r"))
  let #(turn, other) = #(db.fresh("t"), db.fresh("t"))
  let digest = db.ask(store, open, turn)
  let theirs = db.ask(store, approved, other)
  assert db.ask(store, used, turn) == digest
  let assert Ok(_) =
    db.decide(store, approved, "ann", theirs, approvals.Approve)
  let assert Ok(_) = db.decide(store, used, "ann", digest, approvals.Approve)
  let assert Ok(Nil) = db.use_it(store, used, turn)

  let assert Ok(count) = approvals.cancel_all(db)
  assert count >= 2
  assert db.decide(store, open, "ann", digest, approvals.Approve)
    == Error(approvals.Cancelled)
  assert db.use_it(store, approved, other) == Error(approvals.Cancelled)
  assert db.use_it(store, used, turn) == Error(approvals.AlreadyUsed)
  assert db.kinds(db, other)
    == ["approval.requested", "approval.approved", "approval.cancelled"]
  assert action_log.who(db, open)
    |> last
    == [#("approval.cancelled", audit.Installation, None, audit.Done)]
  assert approvals.cancel_all(db) == Ok(0)
}

fn last(entries: List(a)) -> List(a) {
  case entries {
    [] | [_] -> entries
    [_, ..rest] -> last(rest)
  }
}
