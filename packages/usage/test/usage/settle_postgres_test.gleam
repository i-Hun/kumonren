//// Settlement on a real PostgreSQL.

import audit
import gleam/list
import gleam/option.{Some}
import usage
import usage/db

pub fn settle_idempotent_and_conflict_test() -> Nil {
  use db <- db.with_db
  let store = usage.postgres(db)
  let account = db.fresh("a")
  let period = "2026-12"
  let turn = db.fresh("t")
  let id = db.fresh("r")
  assert usage.set_budget(store, account:, period:, limit_micro: 1000)
    == Ok(Nil)
  assert db.reserve(store, id, turn, account, period, 300, 10_000)
    == Ok(usage.Done)
  assert db.mark_sent(store, id) == Ok(Nil)
  assert db.settle(store, id, 120) == Ok(usage.Done)
  assert db.budget(db, account, period)
    == Some(usage.Budget(
      limit_micro: 1000,
      reserved_micro: 0,
      settled_micro: 120,
    ))
  assert db.settle(store, id, 120) == Ok(usage.Repeated)
  assert db.budget(db, account, period)
    == Some(usage.Budget(
      limit_micro: 1000,
      reserved_micro: 0,
      settled_micro: 120,
    ))
  // Another cost, a token count or a model is another settlement.
  assert usage.settle(
      store,
      request_id: id,
      model_actual: "model-1",
      input_tokens: 10,
      output_tokens: 20,
      cost_micro: 121,
      cached_input_tokens: 0,
      cache_write_tokens: 0,
    )
    == Error(usage.SettledDifferently)
  assert usage.settle(
      store,
      request_id: id,
      model_actual: "model-1",
      input_tokens: 11,
      output_tokens: 20,
      cost_micro: 120,
      cached_input_tokens: 0,
      cache_write_tokens: 0,
    )
    == Error(usage.SettledDifferently)
  assert usage.settle(
      store,
      request_id: id,
      model_actual: "model-1",
      input_tokens: 10,
      output_tokens: 21,
      cost_micro: 120,
      cached_input_tokens: 0,
      cache_write_tokens: 0,
    )
    == Error(usage.SettledDifferently)
  assert usage.settle(
      store,
      request_id: id,
      model_actual: "model-2",
      input_tokens: 10,
      output_tokens: 20,
      cost_micro: 120,
      cached_input_tokens: 0,
      cache_write_tokens: 0,
    )
    == Error(usage.SettledDifferently)
  assert db.budget(db, account, period)
    == Some(usage.Budget(
      limit_micro: 1000,
      reserved_micro: 0,
      settled_micro: 120,
    ))
  let assert Ok(events) = audit.events(db, turn)
  assert list.length(
      list.filter(events, fn(event) { event.event.kind == "usage.settled" }),
    )
    == 1
}

pub fn concurrent_equal_settles_debit_once_test() -> Nil {
  use db <- db.with_db
  let store = usage.postgres(db)
  let account = db.fresh("a")
  let period = "2026-12"
  let turn = db.fresh("t")
  let id = db.fresh("r")
  assert usage.set_budget(store, account:, period:, limit_micro: 1000)
    == Ok(Nil)
  assert db.reserve(store, id, turn, account, period, 300, 10_000)
    == Ok(usage.Done)
  assert db.mark_sent(store, id) == Ok(Nil)
  let results = db.at_once(list.repeat(fn() { db.settle(store, id, 120) }, 20))
  assert list.count(results, fn(result) { result == Ok(usage.Done) }) == 1
  assert list.count(results, fn(result) { result == Ok(usage.Repeated) }) == 19
  assert db.budget(db, account, period)
    == Some(usage.Budget(
      limit_micro: 1000,
      reserved_micro: 0,
      settled_micro: 120,
    ))
  let assert Ok(events) = audit.events(db, turn)
  assert list.length(
      list.filter(events, fn(event) { event.event.kind == "usage.settled" }),
    )
    == 1
}

pub fn a_sent_reservation_keeps_its_hold_test() -> Nil {
  use db <- db.with_db
  let store = usage.postgres(db)
  let account = db.fresh("a")
  let period = "2026-12"
  let turn = db.fresh("t")
  let sent = db.fresh("r")
  let released = db.fresh("r")
  assert usage.set_budget(store, account:, period:, limit_micro: 1000)
    == Ok(Nil)
  assert db.reserve(store, sent, turn, account, period, 300, 10_000)
    == Ok(usage.Done)
  assert db.mark_sent(store, sent) == Ok(Nil)
  assert usage.release(store, request_id: sent) == Error(usage.AlreadySent)
  assert db.budget(db, account, period)
    == Some(usage.Budget(
      limit_micro: 1000,
      reserved_micro: 300,
      settled_micro: 0,
    ))
  assert db.reserve(store, released, turn, account, period, 200, 10_000)
    == Ok(usage.Done)
  assert usage.release(store, request_id: released) == Ok(usage.Done)
  assert db.budget(db, account, period)
    == Some(usage.Budget(
      limit_micro: 1000,
      reserved_micro: 300,
      settled_micro: 0,
    ))
  assert usage.release(store, request_id: released) == Ok(usage.Repeated)
  assert db.budget(db, account, period)
    == Some(usage.Budget(
      limit_micro: 1000,
      reserved_micro: 300,
      settled_micro: 0,
    ))
  assert db.settle(store, sent, 120) == Ok(usage.Done)
  assert db.budget(db, account, period)
    == Some(usage.Budget(
      limit_micro: 1000,
      reserved_micro: 0,
      settled_micro: 120,
    ))
}

pub fn settle_before_send_is_refused_test() -> Nil {
  use db <- db.with_db
  let store = usage.postgres(db)
  let account = db.fresh("a")
  let period = "2026-12"
  let turn = db.fresh("t")
  let id = db.fresh("r")
  assert usage.set_budget(store, account:, period:, limit_micro: 1000)
    == Ok(Nil)
  assert db.reserve(store, id, turn, account, period, 100, 10_000)
    == Ok(usage.Done)
  assert db.settle(store, id, 50) == Error(usage.NotSent)
  assert db.budget(db, account, period)
    == Some(usage.Budget(
      limit_micro: 1000,
      reserved_micro: 100,
      settled_micro: 0,
    ))
  assert db.mark_sent(store, id) == Ok(Nil)
  assert db.settle(store, id, 50) == Ok(usage.Done)
  assert db.budget(db, account, period)
    == Some(usage.Budget(
      limit_micro: 1000,
      reserved_micro: 0,
      settled_micro: 50,
    ))
}
