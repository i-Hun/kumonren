//// The limit of requests of one turn on a real PostgreSQL.

import gleam/list
import gleam/option.{Some}
import usage
import usage/database

const period = "2026-12"

pub fn the_request_limit_holds_across_two_periods_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = database.fresh("a")
  let second = "2027-01"
  let turn = database.fresh("t")
  list.each([period, second], fn(period) {
    assert usage.set_budget(store, account:, period:, limit_micro: 1_000_000)
      == Ok(Nil)
  })
  let jobs =
    database.numbers(20)
    |> list.map(fn(number) {
      let period = case number % 2 {
        0 -> second
        _ -> period
      }
      fn() {
        database.reserve_counted(
          store,
          database.fresh("r"),
          turn,
          account,
          period,
          100,
          1_000_000,
          10,
        )
      }
    })
  let results = database.at_once(jobs)
  assert list.count(results, fn(result) { result == Ok(usage.Done) }) == 10
  assert list.count(results, fn(result) {
      result == Error(usage.TurnRequestsExhausted)
    })
    == 10
  let assert Some(first_budget) = database.budget(database, account, period)
  let assert Some(second_budget) = database.budget(database, account, second)
  assert first_budget.reserved_micro + second_budget.reserved_micro == 1000
}

pub fn a_replay_works_on_an_exhausted_request_limit_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = database.fresh("a")
  let turn = database.fresh("t")
  let id = database.fresh("r")
  assert usage.set_budget(store, account:, period:, limit_micro: 1000)
    == Ok(Nil)
  let reserve = fn(id, limit) {
    database.reserve_counted(store, id, turn, account, period, 100, 1000, limit)
  }
  assert reserve(id, 1) == Ok(usage.Done)
  assert reserve(database.fresh("r"), 1) == Error(usage.TurnRequestsExhausted)
  assert reserve(id, 1) == Ok(usage.Repeated)
  // The limit is not stored: another one is still the same request.
  assert reserve(id, 2) == Ok(usage.Repeated)
}

/// A refused request costs the turn no money, but one of its requests.
pub fn a_refunded_request_is_counted_without_money_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = database.fresh("a")
  let turn = database.fresh("t")
  assert usage.set_budget(store, account:, period:, limit_micro: 100) == Ok(Nil)
  let reserve = fn(id) {
    database.reserve_counted(store, id, turn, account, period, 100, 100, 2)
  }
  list.each([database.fresh("r"), database.fresh("r")], fn(id) {
    assert reserve(id) == Ok(usage.Done)
    assert database.refund(store, id) == Error(usage.NotSent)
    assert database.mark_sent(store, id) == Ok(Nil)
    assert database.refund(store, id) == Ok(usage.Done)
    assert database.refund(store, id) == Ok(usage.Repeated)
    assert database.settle(store, id, 10) == Error(usage.AlreadyReleased)
  })
  assert reserve(database.fresh("r")) == Error(usage.TurnRequestsExhausted)
  assert usage.turn_used(database, turn, "") == Ok(#(0, 2))
  let assert Some(budget) = database.budget(database, account, period)
  assert budget.reserved_micro == 0
  assert database.drift_for(database, account) == []
}

pub fn only_a_released_request_is_not_counted_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = database.fresh("a")
  let turn = database.fresh("t")
  let id = database.fresh("r")
  assert usage.set_budget(store, account:, period:, limit_micro: 1000)
    == Ok(Nil)
  let reserve = fn(id) {
    database.reserve_counted(store, id, turn, account, period, 100, 1000, 1)
  }
  let released = database.fresh("r")
  assert reserve(released) == Ok(usage.Done)
  assert reserve(id) == Error(usage.TurnRequestsExhausted)
  assert database.release(store, released) == Ok(usage.Done)
  assert reserve(id) == Ok(usage.Done)
  assert database.mark_sent(store, id) == Ok(Nil)
  assert reserve(database.fresh("r")) == Error(usage.TurnRequestsExhausted)
  assert database.settle(store, id, 10) == Ok(usage.Done)
  assert reserve(database.fresh("r")) == Error(usage.TurnRequestsExhausted)
}
