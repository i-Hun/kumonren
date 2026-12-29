//// Cancelling every unused question of a restored database.

import approvals
import approvals/action_log
import approvals/database
import audit
import gleam/option.{None}

pub fn no_open_or_approved_question_permits_anything_test() -> Nil {
  use database <- database.with_db
  let store = approvals.postgres(database)
  let #(open, approved, used) = #(
    database.fresh("r"),
    database.fresh("r"),
    database.fresh("r"),
  )
  let #(turn, other) = #(database.fresh("t"), database.fresh("t"))
  let digest = database.ask(store, open, turn)
  let theirs = database.ask(store, approved, other)
  assert database.ask(store, used, turn) == digest
  let assert Ok(_) =
    database.decide(store, approved, "ann", theirs, approvals.Approve)
  let assert Ok(_) =
    database.decide(store, used, "ann", digest, approvals.Approve)
  let assert Ok(Nil) = database.use_it(store, used, turn)

  let assert Ok(count) = approvals.cancel_all(database)
  assert count >= 2
  assert database.decide(store, open, "ann", digest, approvals.Approve)
    == Error(approvals.Cancelled)
  assert database.use_it(store, approved, other) == Error(approvals.Cancelled)
  assert database.use_it(store, used, turn) == Error(approvals.AlreadyUsed)
  assert database.kinds(database, other)
    == ["approval.requested", "approval.approved", "approval.cancelled"]
  assert action_log.who(database, open)
    |> last
    == [#("approval.cancelled", audit.Installation, None, audit.Done)]
  assert approvals.cancel_all(database) == Ok(0)
}

fn last(entries: List(a)) -> List(a) {
  case entries {
    [] | [_] -> entries
    [_, ..rest] -> last(rest)
  }
}
