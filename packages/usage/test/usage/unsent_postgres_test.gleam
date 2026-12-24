//// The list of unsent reservations on a real PostgreSQL. `DATABASE_URL` must
//// point at a disposable database with every migration applied.

import gleam/erlang/process
import gleam/list
import usage
import usage/db

pub fn only_old_unsent_reservations_are_listed_test() -> Nil {
  use db <- db.with_db
  let store = usage.postgres(db)
  let account = db.fresh("a")
  let period = "2026-12"
  let lost = db.fresh("r")
  let sent = db.fresh("r")
  assert usage.set_budget(store, account:, period:, limit_micro: 1000)
    == Ok(Nil)
  assert db.reserve(store, lost, db.fresh("t"), account, period, 100, 10_000)
    == Ok(usage.Done)
  assert db.reserve(store, sent, db.fresh("t"), account, period, 100, 10_000)
    == Ok(usage.Done)
  assert db.mark_sent(store, sent) == Ok(Nil)
  let assert Ok(young) = usage.unsent(db, 3600)
  assert !list.contains(young, lost)
  process.sleep(1100)
  let assert Ok(old) = usage.unsent(db, 1)
  assert list.contains(old, lost)
  assert !list.contains(old, sent)
}
