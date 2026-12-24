//// Limits, the budget and a settlement by the operator are in the action log.

import audit
import gleam/list
import gleam/option.{None, Some}
import usage
import usage/action_log
import usage/db.{fresh, mark_sent, reserve, settle, with_db}

pub fn a_limit_that_is_set_and_removed_is_recorded_test() {
  use db <- with_db
  let store = usage.postgres(db)
  let account = "person/" <> fresh("p")
  let set = fn(limit_micro) {
    usage.set_limit(store, account:, period: "all", limit_micro:)
  }
  assert set(Some(5)) == Ok(Nil)
  assert set(None) == Ok(Nil)
  // There is no limit to remove.
  assert set(None) == Ok(Nil)
  assert action_log.who(db, account)
    == [
      #("limit.set", audit.Installation, None, audit.Done),
      #("limit.removed", audit.Installation, None, audit.Done),
    ]
}

pub fn a_budget_is_recorded_only_when_it_changes_test() {
  use db <- with_db
  let store = usage.postgres(db)
  let account = fresh("budget")
  let set = fn(limit_micro) {
    usage.set_budget(store, account:, period: "all", limit_micro:)
  }
  assert set(100) == Ok(Nil)
  assert set(100) == Ok(Nil)
  assert set(200) == Ok(Nil)
  assert list.map(action_log.about(db, account), fn(action) { action.name })
    == ["budget.set", "budget.set"]
}

pub fn a_settlement_by_the_operator_is_recorded_once_test() {
  use db <- with_db
  let store = usage.postgres(db)
  let account = fresh("a")
  let by_engine = fresh("r")
  let by_hand = fresh("r")
  let turn = fresh("t")
  let assert Ok(Nil) =
    usage.set_budget(store, account:, period: "all", limit_micro: 1000)
  let sent = fn(id) {
    let assert Ok(_) = reserve(store, id, turn, account, "all", 100, 10_000)
    let assert Ok(Nil) = mark_sent(store, id)
  }
  let _ = sent(by_engine)
  let _ = sent(by_hand)
  let assert Ok(usage.Done) = settle(store, by_engine, 10)
  let operator = usage.by_operator(db)
  let assert Ok(usage.Done) = settle(operator, by_hand, 10)
  let assert Ok(usage.Repeated) = settle(operator, by_hand, 10)
  assert action_log.who(db, by_engine) == []
  assert action_log.who(db, by_hand)
    == [#("request.settled", audit.Installation, None, audit.Done)]
}
