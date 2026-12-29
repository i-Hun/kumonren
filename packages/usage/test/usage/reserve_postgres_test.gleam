//// The reservation on a real PostgreSQL. `DATABASE_URL` must point at a
//// disposable database with every migration applied.

import audit
import gleam/list
import gleam/option.{None, Some}
import usage
import usage/database

pub fn reserve_counter_accounting_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = database.fresh("a")
  let period = "2026-12"
  let turn = database.fresh("t")
  let id = database.fresh("r")
  assert database.budget(database, database.fresh("a"), period) == None
  assert usage.set_budget(store, account:, period:, limit_micro: 1000)
    == Ok(Nil)
  assert database.reserve(store, id, turn, account, period, 300, 10_000)
    == Ok(usage.Done)
  assert database.budget(database, account, period)
    == Some(usage.Budget(
      limit_micro: 1000,
      reserved_micro: 300,
      settled_micro: 0,
    ))
  assert database.mark_sent(store, id) == Ok(Nil)
  assert database.budget(database, account, period)
    == Some(usage.Budget(
      limit_micro: 1000,
      reserved_micro: 300,
      settled_micro: 0,
    ))
  assert database.settle(store, id, 120) == Ok(usage.Done)
  assert database.budget(database, account, period)
    == Some(usage.Budget(
      limit_micro: 1000,
      reserved_micro: 0,
      settled_micro: 120,
    ))
  // The rest of the hold is free: 880 more still fits under the limit.
  assert database.reserve(
      store,
      database.fresh("r"),
      turn,
      account,
      period,
      880,
      10_000,
    )
    == Ok(usage.Done)
  assert database.drift_for(database, account) == []
}

pub fn ten_of_twenty_reservations_fit_the_budget_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = database.fresh("a")
  let period = "2026-12"
  assert usage.set_budget(store, account:, period:, limit_micro: 1000)
    == Ok(Nil)
  let jobs =
    database.numbers(20)
    |> list.map(fn(_) {
      fn() {
        database.reserve(
          store,
          database.fresh("r"),
          database.fresh("t"),
          account,
          period,
          100,
          100_000,
        )
      }
    })
  let results = database.at_once(jobs)
  assert list.count(results, fn(result) { result == Ok(usage.Done) }) == 10
  assert list.count(results, fn(result) {
      result == Error(usage.BudgetExhausted)
    })
    == 10
  let assert Some(counted) = database.budget(database, account, period)
  assert counted.reserved_micro == 1000
}

pub fn the_turn_limit_holds_across_two_periods_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = database.fresh("a")
  let first = "2026-12"
  let second = "2027-01"
  let turn = database.fresh("t")
  assert usage.set_budget(
      store,
      account:,
      period: first,
      limit_micro: 1_000_000,
    )
    == Ok(Nil)
  assert usage.set_budget(
      store,
      account:,
      period: second,
      limit_micro: 1_000_000,
    )
    == Ok(Nil)
  let jobs =
    database.numbers(20)
    |> list.map(fn(number) {
      let period = case number % 2 {
        0 -> second
        _ -> first
      }
      fn() {
        database.reserve(
          store,
          database.fresh("r"),
          turn,
          account,
          period,
          100,
          1000,
        )
      }
    })
  let results = database.at_once(jobs)
  assert list.count(results, fn(result) { result == Ok(usage.Done) }) == 10
  assert list.count(results, fn(result) {
      result == Error(usage.TurnLimitReached)
    })
    == 10
  let assert Some(first_budget) = database.budget(database, account, first)
  let assert Some(second_budget) = database.budget(database, account, second)
  // Which period won the turn does not matter; the turn holds 1 000 in total.
  assert first_budget.reserved_micro + second_budget.reserved_micro == 1000
}

pub fn one_request_id_is_reserved_once_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = database.fresh("a")
  let period = "2026-12"
  let turn = database.fresh("t")
  let id = database.fresh("r")
  assert usage.set_budget(store, account:, period:, limit_micro: 1000)
    == Ok(Nil)
  let job = fn() {
    database.reserve(store, id, turn, account, period, 100, 10_000)
  }
  let results = database.at_once(list.repeat(job, 20))
  assert list.count(results, fn(result) { result == Ok(usage.Done) }) == 1
  assert list.count(results, fn(result) { result == Ok(usage.Repeated) }) == 19
  let assert Some(counted) = database.budget(database, account, period)
  assert counted.reserved_micro == 100
  let assert Ok(events) = audit.events(database, turn)
  assert list.length(
      list.filter(events, fn(event) { event.event.kind == "usage.reserved" }),
    )
    == 1
}

pub fn one_reservation_is_sent_once_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = database.fresh("a")
  let period = "2026-12"
  let turn = database.fresh("t")
  let id = database.fresh("r")
  assert usage.set_budget(store, account:, period:, limit_micro: 1000)
    == Ok(Nil)
  assert database.reserve(store, id, turn, account, period, 100, 10_000)
    == Ok(usage.Done)
  let results =
    database.at_once(list.repeat(fn() { database.mark_sent(store, id) }, 20))
  assert list.count(results, fn(result) { result == Ok(Nil) }) == 1
  assert list.count(results, fn(result) { result == Error(usage.AlreadySent) })
    == 19
  let assert Some(counted) = database.budget(database, account, period)
  assert counted.reserved_micro == 100
}

pub fn a_replay_works_on_an_exhausted_budget_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = database.fresh("a")
  let period = "2026-12"
  let turn = database.fresh("t")
  let id = database.fresh("r")
  assert usage.set_budget(store, account:, period:, limit_micro: 100) == Ok(Nil)
  assert database.reserve(store, id, turn, account, period, 100, 10_000)
    == Ok(usage.Done)
  // The budget is full, but the same request is still explained by its row.
  assert database.reserve(store, id, turn, account, period, 100, 10_000)
    == Ok(usage.Repeated)
  // A new id does not fit.
  assert database.reserve(
      store,
      database.fresh("r"),
      turn,
      account,
      period,
      1,
      10_000,
    )
    == Error(usage.BudgetExhausted)
  // The same id with another digest is another request.
  assert usage.reserve(
      store,
      request_id: id,
      turn_id: turn,
      account:,
      period:,
      route: "chat",
      request_digest: "sha256:other",
      price_version: "v1",
      maximum_micro: 100,
      turn_limit_micro: 10_000,
      turn_request_limit: 1000,
      shares: [],
    )
    == Error(usage.RequestIdReused)
  // The same id through another budget is still the same row.
  let other = database.fresh("a")
  assert usage.set_budget(store, account: other, period:, limit_micro: 1000)
    == Ok(Nil)
  assert usage.reserve(
      store,
      request_id: id,
      turn_id: turn,
      account: other,
      period:,
      route: "chat",
      request_digest: "sha256:" <> id,
      price_version: "v1",
      maximum_micro: 100,
      turn_limit_micro: 10_000,
      turn_request_limit: 1000,
      shares: [],
    )
    == Error(usage.RequestIdReused)
}

pub fn a_cost_above_the_maximum_is_recorded_in_full_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = database.fresh("a")
  let period = "2026-12"
  let turn = database.fresh("t")
  let id = database.fresh("r")
  assert usage.set_budget(store, account:, period:, limit_micro: 200) == Ok(Nil)
  assert database.reserve(store, id, turn, account, period, 100, 10_000)
    == Ok(usage.Done)
  assert database.mark_sent(store, id) == Ok(Nil)
  assert database.settle(store, id, 150) == Ok(usage.Done)
  assert database.budget(database, account, period)
    == Some(usage.Budget(
      limit_micro: 200,
      reserved_micro: 0,
      settled_micro: 150,
    ))
  // 150 settled plus 51 does not fit under 200.
  assert database.reserve(
      store,
      database.fresh("r"),
      turn,
      account,
      period,
      51,
      10_000,
    )
    == Error(usage.BudgetExhausted)
}

pub fn one_request_id_through_two_budgets_at_once_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let period = "2026-12"
  list.each(database.numbers(20), fn(_) {
    let id = database.fresh("r")
    let first_account = database.fresh("a")
    let second_account = database.fresh("a")
    let first_turn = database.fresh("t")
    let second_turn = database.fresh("t")
    assert usage.set_budget(
        store,
        account: first_account,
        period:,
        limit_micro: 1000,
      )
      == Ok(Nil)
    assert usage.set_budget(
        store,
        account: second_account,
        period:,
        limit_micro: 1000,
      )
      == Ok(Nil)
    let results =
      database.at_once([
        fn() {
          usage.reserve(
            store,
            request_id: id,
            turn_id: first_turn,
            account: first_account,
            period:,
            route: "chat",
            request_digest: "sha256:" <> id,
            price_version: "v1",
            maximum_micro: 100,
            turn_limit_micro: 10_000,
            turn_request_limit: 1000,
            shares: [],
          )
        },
        fn() {
          usage.reserve(
            store,
            request_id: id,
            turn_id: second_turn,
            account: second_account,
            period:,
            route: "chat",
            request_digest: "sha256:" <> id,
            price_version: "v1",
            maximum_micro: 100,
            turn_limit_micro: 10_000,
            turn_request_limit: 1000,
            shares: [],
          )
        },
      ])
    assert list.count(results, fn(result) { result == Ok(usage.Done) }) == 1
    assert list.count(results, fn(result) {
        result == Error(usage.RequestIdReused)
      })
      == 1
    let assert Some(first_budget) =
      database.budget(database, first_account, period)
    let assert Some(second_budget) =
      database.budget(database, second_account, period)
    // One budget holds the money; the other holds nothing.
    assert first_budget.reserved_micro + second_budget.reserved_micro == 100
  })
}

pub fn unknown_budget_and_request_are_typed_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = database.fresh("a")
  let period = "2026-12"
  let id = database.fresh("r")
  assert database.reserve(
      store,
      id,
      database.fresh("t"),
      account,
      period,
      100,
      10_000,
    )
    == Error(usage.UnknownBudget)
  assert database.mark_sent(store, id) == Error(usage.UnknownRequest)
  assert database.settle(store, id, 50) == Error(usage.UnknownRequest)
  assert database.release(store, id) == Error(usage.UnknownRequest)
}
