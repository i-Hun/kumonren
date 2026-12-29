//// The list of unsent reservations on a real PostgreSQL. `DATABASE_URL` must
//// point at a disposable database with every migration applied.

import gleam/erlang/process
import gleam/list
import usage
import usage/database

pub fn only_old_unsent_reservations_are_listed_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = database.fresh("a")
  let period = "2026-12"
  let lost = database.fresh("r")
  let sent = database.fresh("r")
  assert usage.set_budget(store, account:, period:, limit_micro: 1000)
    == Ok(Nil)
  assert database.reserve(
      store,
      lost,
      database.fresh("t"),
      account,
      period,
      100,
      10_000,
    )
    == Ok(usage.Done)
  assert database.reserve(
      store,
      sent,
      database.fresh("t"),
      account,
      period,
      100,
      10_000,
    )
    == Ok(usage.Done)
  assert database.mark_sent(store, sent) == Ok(Nil)
  let assert Ok(young) = usage.unsent(database, 3600)
  assert !list.contains(young, lost)
  process.sleep(1100)
  let assert Ok(old) = usage.unsent(database, 1)
  assert list.contains(old, lost)
  assert !list.contains(old, sent)
}
