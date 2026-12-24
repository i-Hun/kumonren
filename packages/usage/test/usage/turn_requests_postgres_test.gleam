//// The limit of requests of one turn on a real PostgreSQL.

import gleam/list
import gleam/option.{Some}
import usage
import usage/db

const period = "2026-12"

pub fn the_request_limit_holds_across_two_periods_test() -> Nil {
  use db <- db.with_db
  let store = usage.postgres(db)
  let account = db.fresh("a")
  let second = "2027-01"
  let turn = db.fresh("t")
  list.each([period, second], fn(period) {
    assert usage.set_budget(store, account:, period:, limit_micro: 1_000_000)
      == Ok(Nil)
  })
  let jobs =
    db.numbers(20)
    |> list.map(fn(number) {
      let period = case number % 2 {
        0 -> second
        _ -> period
      }
      fn() {
        db.reserve_counted(
          store,
          db.fresh("r"),
          turn,
          account,
          period,
          100,
          1_000_000,
          10,
        )
      }
    })
  let results = db.at_once(jobs)
  assert list.count(results, fn(result) { result == Ok(usage.Done) }) == 10
  assert list.count(results, fn(result) {
      result == Error(usage.TurnRequestsExhausted)
    })
    == 10
  let assert Some(first_budget) = db.budget(db, account, period)
  let assert Some(second_budget) = db.budget(db, account, second)
  assert first_budget.reserved_micro + second_budget.reserved_micro == 1000
}

pub fn a_replay_works_on_an_exhausted_request_limit_test() -> Nil {
  use db <- db.with_db
  let store = usage.postgres(db)
  let account = db.fresh("a")
  let turn = db.fresh("t")
  let id = db.fresh("r")
  assert usage.set_budget(store, account:, period:, limit_micro: 1000)
    == Ok(Nil)
  let reserve = fn(id, limit) {
    db.reserve_counted(store, id, turn, account, period, 100, 1000, limit)
  }
  assert reserve(id, 1) == Ok(usage.Done)
  assert reserve(db.fresh("r"), 1) == Error(usage.TurnRequestsExhausted)
  assert reserve(id, 1) == Ok(usage.Repeated)
  // The limit is not stored: another one is still the same request.
  assert reserve(id, 2) == Ok(usage.Repeated)
}

pub fn only_a_released_request_is_not_counted_test() -> Nil {
  use db <- db.with_db
  let store = usage.postgres(db)
  let account = db.fresh("a")
  let turn = db.fresh("t")
  let id = db.fresh("r")
  assert usage.set_budget(store, account:, period:, limit_micro: 1000)
    == Ok(Nil)
  let reserve = fn(id) {
    db.reserve_counted(store, id, turn, account, period, 100, 1000, 1)
  }
  let released = db.fresh("r")
  assert reserve(released) == Ok(usage.Done)
  assert reserve(id) == Error(usage.TurnRequestsExhausted)
  assert db.release(store, released) == Ok(usage.Done)
  assert reserve(id) == Ok(usage.Done)
  assert db.mark_sent(store, id) == Ok(Nil)
  assert reserve(db.fresh("r")) == Error(usage.TurnRequestsExhausted)
  assert db.settle(store, id, 10) == Ok(usage.Done)
  assert reserve(db.fresh("r")) == Error(usage.TurnRequestsExhausted)
}
