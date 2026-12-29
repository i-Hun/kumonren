//// Which rows the steps of a request lock, and in which order, on a real
//// PostgreSQL. Every request of an installation changes the row of the budget,
//// so nobody may hold it while waiting for something else.

import audit
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{Some}
import pog
import storage
import usage
import usage/database
import usage/sql

const period = "all"

fn budgeted(store: usage.Store, limit: Int) -> String {
  let account = database.fresh("a")
  let assert Ok(Nil) =
    usage.set_budget(store, account:, period:, limit_micro: limit)
  account
}

fn capped(store: usage.Store, prefix: String, limit: Int) -> String {
  let share = database.fresh(prefix)
  let assert Ok(Nil) =
    usage.set_limit(store, account: share, period:, limit_micro: Some(limit))
  share
}

/// Runs `work` while another transaction holds the total of `share`.
fn while_total_is_locked(
  database: pog.Connection,
  share: String,
  work: fn() -> Nil,
) -> Nil {
  let inbox = process.new_subject()
  process.spawn(fn() {
    let done = process.new_subject()
    let assert Ok(Nil) =
      storage.transaction(
        database,
        on_failure: fn(failure) { failure },
        run: fn(transaction) {
          let assert Ok(_) = sql.bump_share_total(transaction, share, period, 0)
          process.send(inbox, done)
          let assert Ok(Nil) = process.receive(done, within: 10_000)
          Ok(Nil)
        },
      )
  })
  let assert Ok(done) = process.receive(inbox, within: 5000)
  work()
  process.send(done, Nil)
}

/// While `step` waits for the total of `share`, a request of somebody else goes
/// through the same budget.
fn others_pass(
  database: pog.Connection,
  account: String,
  share: String,
  step: fn() -> Result(usage.Outcome, usage.Refusal),
) -> Nil {
  let store = usage.postgres(database)
  let waiting = process.new_subject()
  let other = process.new_subject()
  while_total_is_locked(database, share, fn() {
    process.spawn(fn() { process.send(waiting, step()) })
    assert process.receive(waiting, within: 300) == Error(Nil)
    process.spawn(fn() {
      process.send(
        other,
        database.reserve_shared(store, database.fresh("r"), account, [], 100),
      )
    })
    assert process.receive(other, within: 2000) == Ok(Ok(usage.Done))
  })
  assert process.receive(waiting, within: 5000) == Ok(Ok(usage.Done))
}

pub fn a_step_that_waits_does_not_hold_the_budget_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = budgeted(store, 1_000_000)
  let person = database.fresh("person/p")
  let #(released, settled) = #(database.fresh("r"), database.fresh("r"))
  let reserve = fn(id) {
    database.reserve_shared(store, id, account, [person], 100)
  }
  assert reserve(released) == Ok(usage.Done)
  assert reserve(settled) == Ok(usage.Done)
  assert database.mark_sent(store, settled) == Ok(Nil)

  others_pass(database, account, person, fn() { reserve(database.fresh("r")) })
  others_pass(database, account, person, fn() {
    database.release(store, released)
  })
  others_pass(database, account, person, fn() {
    database.settle(usage.by_operator(database), settled, 60)
  })
  assert database.drift_for(database, account) == []
}

pub fn twenty_reservations_never_pass_a_limit_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  // The budget has room for `budget` requests, the share for `cap`.
  let run = fn(budget, cap, refusal) {
    let account = budgeted(store, budget * 100)
    let team = database.fresh("team/t")
    let person = capped(store, "person/p", cap * 100)
    let answers =
      database.numbers(20)
      |> list.map(fn(_) {
        fn() {
          database.reserve_shared(
            store,
            database.fresh("r"),
            account,
            [team, person],
            100,
          )
        }
      })
      |> database.in_turns(4)
    let fit = int.min(budget, cap)
    assert list.count(answers, fn(answer) { answer == Ok(usage.Done) }) == fit
    assert list.count(answers, fn(answer) { answer == Error(refusal(person)) })
      == 20 - fit
    let assert Some(counted) = database.budget(database, account, period)
    assert counted.reserved_micro == fit * 100
    let assert Ok(pog.Returned(rows: [total], ..)) =
      sql.read_share_total(database, person, period)
    assert total.kept_micro == fit * 100
    assert total.summed_micro == fit * 100
  }
  run(7, 20, fn(_) { usage.BudgetExhausted })
  run(20, 7, usage.LimitReached)
}

/// Four callers for the four connections of the pool: `TryAgain` can only be a
/// deadlock.
pub fn steps_of_two_shared_accounts_do_not_deadlock_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = budgeted(store, 1_000_000)
  let #(person, team) = #(database.fresh("person/p"), database.fresh("team/t"))
  let answers =
    database.numbers(120)
    |> list.map(fn(number) {
      let shares = case number % 2 {
        0 -> [person, team]
        _ -> [team, person]
      }
      fn() {
        let id = database.fresh("r")
        let reserved = database.reserve_shared(store, id, account, shares, 100)
        let ended = case number % 3 {
          0 -> database.release(store, id)
          _ -> {
            assert database.mark_sent(store, id) == Ok(Nil)
            database.settle(store, id, 130)
          }
        }
        #(reserved, ended)
      }
    })
    |> database.in_turns(4)
  assert list.filter(answers, fn(answer) {
      answer != #(Ok(usage.Done), Ok(usage.Done))
    })
    == []
  assert database.budget(database, account, period)
    == Some(usage.Budget(
      limit_micro: 1_000_000,
      reserved_micro: 0,
      settled_micro: 80 * 130,
    ))
  assert database.drift_for(database, person) == []
}

/// The budget comes first, then the limits by account, then the turn, whatever
/// is found out first. Nothing of a refused request stays.
pub fn a_request_that_breaks_two_limits_names_the_same_one_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let refused = fn(account, share, turn_limit, refusal) {
    let #(id, turn) = #(database.fresh("r"), database.fresh("t"))
    let answer =
      usage.reserve(
        store,
        request_id: id,
        turn_id: turn,
        account:,
        period:,
        route: "chat",
        request_digest: "sha256:" <> id,
        price_version: "v1",
        maximum_micro: 100,
        turn_limit_micro: turn_limit,
        turn_request_limit: 1,
        shares: [share],
      )
    assert answer == Error(refusal)
    assert usage.has_reservation(database, id) == Ok(False)
    assert audit.events(database, turn) == Ok([])
  }
  let #(rich, poor) = #(budgeted(store, 1000), budgeted(store, 99))
  let person = capped(store, "person/p", 99)
  let free = database.fresh("person/p")
  let unknown = database.fresh("a")
  refused(unknown, person, 99, usage.UnknownBudget)
  refused(unknown, free, 1000, usage.UnknownBudget)
  refused(poor, person, 99, usage.BudgetExhausted)
  refused(poor, free, 99, usage.BudgetExhausted)
  refused(poor, free, 1000, usage.BudgetExhausted)
  refused(rich, person, 99, usage.LimitReached(person))
  refused(rich, person, 1000, usage.LimitReached(person))
  refused(rich, free, 99, usage.TurnLimitReached)

  let id = database.fresh("r")
  assert database.reserve_shared(store, id, rich, [free], 100) == Ok(usage.Done)
  assert database.reserve_shared(store, id, unknown, [free], 100)
    == Error(usage.UnknownBudget)
  assert database.reserve_shared(store, id, poor, [free], 100)
    == Error(usage.RequestIdReused)
}
