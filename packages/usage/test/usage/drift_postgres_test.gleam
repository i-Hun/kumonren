//// Drift on a real PostgreSQL. A test changes a counter behind the API and
//// puts it back at the end.

import usage
import usage/db.{drift_for, fresh, with_db}
import usage/sql

pub fn unexplained_debit_is_detected_test() {
  use db <- with_db
  let store = usage.postgres(db)
  let account = fresh("a")
  let period = "2026-12"
  assert usage.set_budget(store, account:, period:, limit_micro: 1000)
    == Ok(Nil)
  assert drift_for(db, account) == []
  let assert Ok(_) = sql.bump_settled(db, account, period)
  let assert [entry] = drift_for(db, account)
  assert entry
    == usage.Drift(
      account:,
      period:,
      settled_micro: 1,
      charged_micro: 0,
      reserved_micro: 0,
      held_micro: 0,
    )
  let assert Ok(_) = sql.restore_settled(db, account, period, 0)
  assert drift_for(db, account) == []
}
