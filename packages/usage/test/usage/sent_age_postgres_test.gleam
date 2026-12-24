//// The age of a send on a real PostgreSQL. `DATABASE_URL` must point at a
//// disposable database with every migration applied.

import gleam/erlang/process
import usage
import usage/db

pub fn the_age_of_a_send_counts_from_the_send_test() -> Nil {
  use db <- db.with_db
  let store = usage.postgres(db)
  let account = db.fresh("a")
  let period = "2026-12"
  let id = db.fresh("r")
  assert usage.set_budget(store, account:, period:, limit_micro: 1000)
    == Ok(Nil)
  assert db.reserve(store, id, db.fresh("t"), account, period, 300, 10_000)
    == Ok(usage.Done)
  process.sleep(1200)
  assert db.mark_sent(store, id) == Ok(Nil)
  let assert Ok(young) = usage.sent_age_ms(store, request_id: id)
  assert young >= 0 && young < 1000
  process.sleep(1200)
  let assert Ok(older) = usage.sent_age_ms(store, request_id: id)
  assert older >= 1200
}

pub fn a_request_that_was_never_reserved_has_no_age_test() -> Nil {
  use db <- db.with_db
  let store = usage.postgres(db)
  assert usage.sent_age_ms(store, request_id: db.fresh("r"))
    == Error(usage.UnknownRequest)
}
