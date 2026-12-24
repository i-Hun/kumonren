//// The kept total of a share, on a real PostgreSQL. It must always equal the
//// sum over the history of the share.

import gleam/list
import gleam/option.{Some}
import pog
import usage
import usage/db
import usage/sql

const period = "all"

fn budgeted(store: usage.Store) -> String {
  let account = db.fresh("a")
  let assert Ok(Nil) =
    usage.set_budget(store, account:, period:, limit_micro: 1_000_000)
  account
}

/// The total of a share, after a check that its history explains it.
fn total(db: pog.Connection, share: String) -> Int {
  let assert Ok(pog.Returned(rows: [row], ..)) =
    sql.read_share_total(db, share, period)
  assert row.kept_micro == row.summed_micro
  row.kept_micro
}

pub fn every_step_moves_the_totals_of_both_shares_test() -> Nil {
  use db <- db.with_db
  let store = usage.postgres(db)
  let account = budgeted(store)
  let person = db.fresh("person/p")
  let team = db.fresh("team/t")
  let shares = [team, person]
  let totals = fn() { #(total(db, person), total(db, team)) }
  let #(below, above, released) = #(db.fresh("r"), db.fresh("r"), db.fresh("r"))

  assert totals() == #(0, 0)
  assert db.reserve_shared(store, below, account, shares, 100) == Ok(usage.Done)
  assert totals() == #(100, 100)
  assert db.reserve_shared(store, below, account, shares, 100)
    == Ok(usage.Repeated)
  assert totals() == #(100, 100)
  // The other request counts for the person only.
  assert db.reserve_shared(store, above, account, [person], 200)
    == Ok(usage.Done)
  assert totals() == #(300, 100)

  assert db.mark_sent(store, below) == Ok(Nil)
  assert db.mark_sent(store, below) == Error(usage.AlreadySent)
  assert db.mark_sent(store, above) == Ok(Nil)
  assert totals() == #(300, 100)

  assert db.settle(store, below, 40) == Ok(usage.Done)
  assert totals() == #(240, 40)
  assert db.settle(store, below, 40) == Ok(usage.Repeated)
  assert db.settle(store, below, 41) == Error(usage.SettledDifferently)
  assert totals() == #(240, 40)

  // The cost may be above the maximum, and the operator may type it in.
  let operator = usage.by_operator(db)
  assert db.settle(operator, above, 250) == Ok(usage.Done)
  assert totals() == #(290, 40)
  assert db.settle(operator, above, 250) == Ok(usage.Repeated)
  assert totals() == #(290, 40)

  assert db.reserve_shared(store, released, account, shares, 7)
    == Ok(usage.Done)
  assert totals() == #(297, 47)
  assert db.release(store, released) == Ok(usage.Done)
  assert totals() == #(290, 40)
  assert db.release(store, released) == Ok(usage.Repeated)
  assert db.release(store, below) == Error(usage.AlreadySettled)
  assert totals() == #(290, 40)
}

/// Settlement writes the state first. The total must not depend on that.
pub fn a_charge_counts_only_for_a_settled_request_test() -> Nil {
  use db <- db.with_db
  let store = usage.postgres(db)
  let share = db.fresh("person/p")
  let id = db.fresh("r")
  assert db.reserve_shared(store, id, budgeted(store), [share], 100)
    == Ok(usage.Done)
  let set_state = fn(state) {
    let assert Ok(_) = sql.set_reservation_state(db, id, state)
    total(db, share)
  }
  let assert Ok(_) = sql.insert_charge(db, id, 40)
  assert total(db, share) == 100
  assert set_state("settled") == 40
  assert set_state("released") == 0
  assert set_state("settled") == 40
  assert set_state("sent") == 100
}

/// Reservations, settlements and releases through two budgets meet on the same
/// two shares. Only one order of locks keeps them from a deadlock, which would
/// answer `TryAgain`.
pub fn steps_at_the_same_time_give_the_exact_totals_test() -> Nil {
  use db <- db.with_db
  let store = usage.postgres(db)
  let budgets = [budgeted(store), budgeted(store)]
  let #(person, team) = #(db.fresh("person/p"), db.fresh("team/t"))
  let reserve = fn(account) {
    let id = db.fresh("r")
    #(id, db.reserve_shared(store, id, account, [team, person], 100))
  }
  let reserved = fn() {
    use _ <- list.flat_map(db.numbers(30))
    use account <- list.map(budgets)
    let assert #(id, Ok(usage.Done)) = reserve(account)
    id
  }
  let to_release = reserved()
  let to_settle = reserved()
  list.each(to_settle, fn(id) {
    let assert Ok(Nil) = db.mark_sent(store, id)
  })
  assert total(db, person) == 12_000

  let jobs =
    list.zip(to_release, to_settle)
    |> list.index_map(fn(ids, index) {
      let account = case index % 2 {
        0 -> list.first(budgets)
        _ -> list.last(budgets)
      }
      let assert Ok(account) = account
      [
        fn() { db.release(store, ids.0) },
        fn() { reserve(account).1 },
        fn() { db.settle(store, ids.1, 130) },
      ]
    })
    |> list.flatten
  let answers = db.at_once(jobs)
  assert list.filter(answers, fn(answer) { answer != Ok(usage.Done) }) == []
  // 60 settled at 130 and 60 new ones held at 100.
  assert total(db, person) == 60 * 130 + 60 * 100
  assert total(db, team) == 60 * 130 + 60 * 100
}

pub fn a_limit_holds_exactly_at_its_edge_test() -> Nil {
  use db <- db.with_db
  let store = usage.postgres(db)
  let account = budgeted(store)
  let person = db.fresh("person/p")
  let assert Ok(Nil) =
    usage.set_limit(store, account: person, period:, limit_micro: Some(300))
  let reserve = fn(id, maximum) {
    db.reserve_shared(store, id, account, [person], maximum)
  }
  let exhausted = fn() {
    usage.exhausted(db, account:, period:, shares: [person])
  }
  let #(settled, released) = #(db.fresh("r"), db.fresh("r"))
  assert exhausted() == Ok(False)
  assert reserve(settled, 100) == Ok(usage.Done)
  assert db.mark_sent(store, settled) == Ok(Nil)
  assert db.settle(store, settled, 120) == Ok(usage.Done)
  // 180 are left.
  assert reserve(db.fresh("r"), 181) == Error(usage.LimitReached(person))
  assert reserve(released, 180) == Ok(usage.Done)
  assert exhausted() == Ok(True)
  assert reserve(db.fresh("r"), 1) == Error(usage.LimitReached(person))
  assert db.release(store, released) == Ok(usage.Done)
  assert exhausted() == Ok(False)
  assert reserve(db.fresh("r"), 179) == Ok(usage.Done)
  assert exhausted() == Ok(False)
  assert reserve(db.fresh("r"), 2) == Error(usage.LimitReached(person))
  assert reserve(db.fresh("r"), 1) == Ok(usage.Done)
  assert exhausted() == Ok(True)
}

pub fn an_unexplained_total_is_drift_test() -> Nil {
  use db <- db.with_db
  let store = usage.postgres(db)
  let share = db.fresh("person/p")
  assert db.reserve_shared(store, db.fresh("r"), budgeted(store), [share], 100)
    == Ok(usage.Done)
  assert db.drift_for(db, share) == []
  let assert Ok(_) = sql.bump_share_total(db, share, period, 1)
  assert db.drift_for(db, share)
    == [
      usage.ShareDrift(
        account: share,
        period:,
        used_micro: 101,
        counted_micro: 100,
      ),
    ]
  let assert Ok(_) = sql.bump_share_total(db, share, period, -1)
  assert db.drift_for(db, share) == []
}

/// Both take the totals before the budget. In another order for one of them the
/// two wait for each other.
pub fn releases_and_reservations_do_not_deadlock_test() -> Nil {
  use db <- db.with_db
  let store = usage.postgres(db)
  let account = budgeted(store)
  let person = db.fresh("person/p")
  let held = list.map(db.numbers(100), fn(_) { db.fresh("r") })
  list.each(held, fn(id) {
    assert db.reserve_shared(store, id, account, [person], 10) == Ok(usage.Done)
  })
  let answers =
    held
    |> list.flat_map(fn(id) {
      [
        fn() { db.release(store, id) },
        fn() { db.reserve_shared(store, db.fresh("r"), account, [person], 7) },
      ]
    })
    |> db.at_once
  assert list.filter(answers, fn(answer) { answer != Ok(usage.Done) }) == []
  assert total(db, person) == 700
}
