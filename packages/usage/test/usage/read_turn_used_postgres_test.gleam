//// Reconstructing the status line of a previous request on real PostgreSQL.

import gleam/option.{None, Some}
import storage
import usage
import usage/db

pub fn the_status_line_counts_only_reservations_before_the_request_test() -> Nil {
  use db <- db.with_db
  let store = usage.postgres(db)
  let account = db.fresh("a")
  let turn = db.fresh("t")
  let other = db.fresh("t")
  assert usage.set_budget(store, account:, period: "all", limit_micro: 10_000)
    == Ok(Nil)
  let reserve = fn(id, turn) {
    assert db.reserve(store, id, turn, account, "all", 100, 10_000)
      == Ok(usage.Done)
  }
  let first = turn <> "/model-1"
  let request = turn <> "/model-2"
  let released = db.fresh("r")
  reserve(db.fresh("r"), other)
  reserve(first, turn)
  assert db.mark_sent(store, first) == Ok(Nil)
  assert db.settle(store, first, 13) == Ok(usage.Done)
  reserve(released, turn)
  assert db.release(store, released) == Ok(usage.Done)
  reserve(first <> "/2", turn)
  assert db.mark_sent(store, first <> "/2") == Ok(Nil)
  reserve(db.fresh("r"), turn)
  reserve(request, turn)
  reserve(request <> "/2", turn)
  reserve(turn <> "/model-10", turn)
  assert usage.before_request(db, turn, request) == Ok(#(213, 3))
  let assert Error(storage.Defect(..)) =
    usage.before_request(db, other, request)
  let assert Error(storage.Defect(..)) =
    usage.before_request(db, turn, db.fresh("r"))
  assert usage.before_request(db, turn, first) == Ok(#(0, 0))
}

pub fn attempts_keep_their_own_charges_and_unknowns_in_send_order_test() -> Nil {
  use db <- db.with_db
  let store = usage.postgres(db)
  let account = db.fresh("a")
  let turn = db.fresh("t")
  let id = turn <> "/summary-1"
  assert usage.set_budget(store, account:, period: "all", limit_micro: 10_000)
    == Ok(Nil)
  let send = fn(request, turn) {
    assert db.reserve(store, request, turn, account, "all", 100, 10_000)
      == Ok(usage.Done)
    assert db.mark_sent(store, request) == Ok(Nil)
  }
  send(id, turn)
  send(id <> "/2", turn)
  send(id <> "/3", db.fresh("other"))
  send(id <> "0", turn)
  send(id <> "/10", turn)
  let assert Ok(lower) = usage.sent_age_ms(store, request_id: id)
  assert usage.settle(
      store,
      request_id: id,
      model_actual: "chat",
      input_tokens: 40,
      output_tokens: 11,
      cached_input_tokens: 27,
      cache_write_tokens: 2,
      cost_micro: 17,
    )
    == Ok(usage.Done)
  let assert Ok(upper) = usage.sent_age_ms(store, request_id: id)
  assert db.settle(store, id <> "/10", 9) == Ok(usage.Done)
  let assert Ok([first, pending, last]) = usage.attempts(db, turn, id)
  assert first.request_id == id
  let assert Some(elapsed) = first.latency_ms
  assert elapsed >= lower && elapsed <= upper
  assert first.cost_micro == Some(17)
  assert first.cached_input_tokens == Some(27)
  assert pending.request_id == id <> "/2"
  assert pending.latency_ms == None
  assert pending.cost_micro == None
  assert pending.cached_input_tokens == None
  assert last.request_id == id <> "/10"
  assert last.cost_micro == Some(9)
  assert last.cached_input_tokens == Some(0)
  assert usage.attempts(db, turn, db.fresh("absent")) == Ok([])
}
