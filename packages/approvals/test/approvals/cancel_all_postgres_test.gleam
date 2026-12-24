//// Cancelling every unused question of a restored database.

import approvals
import approvals/action_log
import approvals/db.{ask, decide, fresh, kinds, use_it, with_db}
import audit
import gleam/option.{None}

pub fn no_open_or_approved_question_permits_anything_test() {
  use db <- with_db
  let store = approvals.postgres(db)
  let #(open, approved, used) = #(fresh("r"), fresh("r"), fresh("r"))
  let #(turn, other) = #(fresh("t"), fresh("t"))
  let digest = ask(store, open, turn)
  let theirs = ask(store, approved, other)
  assert ask(store, used, turn) == digest
  let assert Ok(_) = decide(store, approved, "ann", theirs, approvals.Approve)
  let assert Ok(_) = decide(store, used, "ann", digest, approvals.Approve)
  let assert Ok(Nil) = use_it(store, used, turn)

  let assert Ok(count) = approvals.cancel_all(db)
  assert count >= 2
  assert decide(store, open, "ann", digest, approvals.Approve)
    == Error(approvals.Cancelled)
  assert use_it(store, approved, other) == Error(approvals.Cancelled)
  assert use_it(store, used, turn) == Error(approvals.AlreadyUsed)
  assert kinds(db, other)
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
