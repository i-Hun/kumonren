//// Each contender owns a different turn. Only one ceiling has room for
//// exactly one hold; all other ceilings must still see the same money.

import gleam/list
import gleam/option.{Some}
import limit_windows
import pog
import usage
import usage/database

const windows = ["all", limit_windows.day, limit_windows.month]

pub fn each_share_window_and_the_installation_can_stop_the_race_test() -> Nil {
  use db <- database.with_db
  list.each(windows, fn(window) {
    race(db, "person/", window)
    race(db, "team/", window)
  })
  race(db, "key/", "all")
  race(db, "installation", "all")
}

fn race(db: pog.Connection, scope: String, window: String) -> Nil {
  let store = usage.postgres(db)
  let account = database.fresh("installation")
  let person = database.fresh("person/p")
  let team = database.fresh("team/t")
  let key = database.fresh("key/k")
  let shares = [person, team, database.fresh("team/other"), key]
  let binding = case scope {
    "person/" -> person
    "team/" -> team
    "key/" -> key
    _ -> account
  }
  let budget = case binding == account {
    True -> 100
    False -> 1000
  }
  let assert Ok(Nil) =
    usage.set_budget(store, account:, period: "all", limit_micro: budget)
  list.each(shares, fn(share) {
    use period <- list.each(windows)
    let limit = case share == binding && period == window {
      True -> 100
      False -> 1000
    }
    let assert Ok(Nil) =
      usage.set_limit(store, account: share, period:, limit_micro: Some(limit))
    Nil
  })
  let reserve = fn(id) {
    database.reserve_shared(store, id, account, shares, 100)
  }
  let attempts =
    database.numbers(4)
    |> list.map(fn(_) {
      let id = database.fresh("request")
      fn() { #(id, reserve(id)) }
    })
    |> database.at_once
  let assert [#(winner, _)] =
    list.filter(attempts, fn(a) { a.1 == Ok(usage.Done) })
  let denied = case binding == account {
    True -> usage.BudgetExhausted
    False -> usage.LimitReached(binding)
  }
  let losers = list.filter(attempts, fn(a) { a.0 != winner })
  list.each(losers, fn(a) {
    assert a.1 == Error(denied)
    assert database.release(store, a.0) == Error(usage.UnknownRequest)
  })
  let totals = fn(held, spent) {
    assert database.budget(db, account, "all")
      == Some(usage.Budget(budget, held, spent))
    let assert Ok(rows) = limit_windows.read(db, shares, "all")
    assert list.length(rows) == 12
    list.each(rows, fn(row) {
      assert row.used_micro == held + spent
    })
  }
  assert reserve(winner) == Ok(usage.Repeated)
  totals(100, 0)
  assert database.release(store, winner) == Ok(usage.Done)
  assert database.release(store, winner) == Ok(usage.Repeated)
  assert reserve(winner) == Ok(usage.Repeated)
  totals(0, 0)
  let assert [#(retry, _), ..] = losers
  assert reserve(retry) == Ok(usage.Done)
  assert database.mark_sent(store, retry) == Ok(Nil)
  assert database.settle(store, retry, 37) == Ok(usage.Done)
  assert database.settle(store, retry, 37) == Ok(usage.Repeated)
  assert reserve(retry) == Ok(usage.Repeated)
  totals(0, 37)
  assert database.drift_for(db, account) == []
}
