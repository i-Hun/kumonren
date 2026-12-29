//// The kept total of a share, on a real PostgreSQL. It must always equal the
//// sum over the history of the share.

import gleam/list
import gleam/option.{Some}
import pog
import usage
import usage/database
import usage/sql

const period = "all"

fn budgeted(store: usage.Store) -> String {
  let account = database.fresh("a")
  let assert Ok(Nil) =
    usage.set_budget(store, account:, period:, limit_micro: 1_000_000)
  account
}

/// Runs the jobs in groups as large as the pool, and each must be done. A job
/// that waited for a connection could be refused, and that answer is the same as
/// of a deadlock.
fn all_done(jobs: List(fn() -> Result(usage.Outcome, usage.Refusal))) -> Nil {
  use group <- list.each(list.sized_chunk(jobs, 4))
  assert list.unique(database.at_once(group)) == [Ok(usage.Done)]
}

/// The total of a share, after a check that its history explains it.
fn total(database: pog.Connection, share: String) -> Int {
  let assert Ok(pog.Returned(rows: [row], ..)) =
    sql.read_share_total(database, share, period)
  assert row.kept_micro == row.summed_micro
  row.kept_micro
}

pub fn every_step_moves_the_totals_of_both_shares_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = budgeted(store)
  let person = database.fresh("person/p")
  let team = database.fresh("team/t")
  let shares = [team, person]
  let totals = fn() { #(total(database, person), total(database, team)) }
  let #(below, above, released) = #(
    database.fresh("r"),
    database.fresh("r"),
    database.fresh("r"),
  )

  assert totals() == #(0, 0)
  assert database.reserve_shared(store, below, account, shares, 100)
    == Ok(usage.Done)
  assert totals() == #(100, 100)
  assert database.reserve_shared(store, below, account, shares, 100)
    == Ok(usage.Repeated)
  assert totals() == #(100, 100)
  // The other request counts for the person only.
  assert database.reserve_shared(store, above, account, [person], 200)
    == Ok(usage.Done)
  assert totals() == #(300, 100)

  assert database.mark_sent(store, below) == Ok(Nil)
  assert database.mark_sent(store, below) == Error(usage.AlreadySent)
  assert database.mark_sent(store, above) == Ok(Nil)
  assert totals() == #(300, 100)

  assert database.settle(store, below, 40) == Ok(usage.Done)
  assert totals() == #(240, 40)
  assert database.settle(store, below, 40) == Ok(usage.Repeated)
  assert database.settle(store, below, 41) == Error(usage.SettledDifferently)
  assert totals() == #(240, 40)

  // The cost may be above the maximum, and the operator may type it in.
  let operator = usage.by_operator(database)
  assert database.settle(operator, above, 250) == Ok(usage.Done)
  assert totals() == #(290, 40)
  assert database.settle(operator, above, 250) == Ok(usage.Repeated)
  assert totals() == #(290, 40)

  assert database.reserve_shared(store, released, account, shares, 7)
    == Ok(usage.Done)
  assert totals() == #(297, 47)
  assert database.release(store, released) == Ok(usage.Done)
  assert totals() == #(290, 40)
  assert database.release(store, released) == Ok(usage.Repeated)
  assert database.release(store, below) == Error(usage.AlreadySettled)
  assert totals() == #(290, 40)
}

/// Settlement writes the state first. The total must not depend on that.
pub fn a_charge_counts_only_for_a_settled_request_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let share = database.fresh("person/p")
  let id = database.fresh("r")
  assert database.reserve_shared(store, id, budgeted(store), [share], 100)
    == Ok(usage.Done)
  let set_state = fn(state) {
    let assert Ok(_) = sql.set_reservation_state(database, id, state)
    total(database, share)
  }
  let assert Ok(_) = sql.insert_charge(database, id, 40)
  assert total(database, share) == 100
  assert set_state("settled") == 40
  assert set_state("released") == 0
  assert set_state("settled") == 40
  assert set_state("sent") == 100
}

/// Reservations, settlements and releases through two budgets meet on the same
/// two shares. Only one order of locks keeps them from a deadlock, which would
/// answer `TryAgain`.
pub fn steps_at_the_same_time_give_the_exact_totals_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let budgets = [budgeted(store), budgeted(store)]
  let #(person, team) = #(database.fresh("person/p"), database.fresh("team/t"))
  let reserve = fn(account) {
    let id = database.fresh("r")
    #(id, database.reserve_shared(store, id, account, [team, person], 100))
  }
  let reserved = fn() {
    use _ <- list.flat_map(database.numbers(30))
    use account <- list.map(budgets)
    let assert #(id, Ok(usage.Done)) = reserve(account)
    id
  }
  let to_release = reserved()
  let to_settle = reserved()
  list.each(to_settle, fn(id) {
    let assert Ok(Nil) = database.mark_sent(store, id)
  })
  assert total(database, person) == 12_000

  let jobs =
    list.zip(to_release, to_settle)
    |> list.index_map(fn(ids, index) {
      let account = case index % 2 {
        0 -> list.first(budgets)
        _ -> list.last(budgets)
      }
      let assert Ok(account) = account
      [
        fn() { database.release(store, ids.0) },
        fn() { reserve(account).1 },
        fn() { database.settle(store, ids.1, 130) },
      ]
    })
    |> list.flatten
  all_done(jobs)
  // 60 settled at 130 and 60 new ones held at 100.
  assert total(database, person) == 60 * 130 + 60 * 100
  assert total(database, team) == 60 * 130 + 60 * 100
}

/// A cached token is cheaper. The total counts the cost of the charge, so it
/// counts the cheaper price too.
pub fn a_settlement_with_cached_tokens_counts_its_cost_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let person = database.fresh("person/p")
  let id = database.fresh("r")
  assert database.reserve_shared(store, id, budgeted(store), [person], 100)
    == Ok(usage.Done)
  assert database.mark_sent(store, id) == Ok(Nil)
  assert usage.settle(
      store,
      request_id: id,
      model_actual: "m",
      input_tokens: 10,
      output_tokens: 1,
      cached_input_tokens: 6,
      cache_write_tokens: 3,
      cost_micro: 30,
    )
    == Ok(usage.Done)
  assert total(database, person) == 30
  assert database.drift_for(database, person) == []
}

pub fn a_limit_holds_exactly_at_its_edge_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = budgeted(store)
  let person = database.fresh("person/p")
  let assert Ok(Nil) =
    usage.set_limit(store, account: person, period:, limit_micro: Some(300))
  let reserve = fn(id, maximum) {
    database.reserve_shared(store, id, account, [person], maximum)
  }
  let exhausted = fn() {
    usage.exhausted(database, account:, period:, shares: [person])
  }
  let #(settled, released) = #(database.fresh("r"), database.fresh("r"))
  assert exhausted() == Ok(False)
  assert reserve(settled, 100) == Ok(usage.Done)
  assert database.mark_sent(store, settled) == Ok(Nil)
  assert database.settle(store, settled, 120) == Ok(usage.Done)
  // 180 are left.
  assert reserve(database.fresh("r"), 181) == Error(usage.LimitReached(person))
  assert reserve(released, 180) == Ok(usage.Done)
  assert exhausted() == Ok(True)
  assert reserve(database.fresh("r"), 1) == Error(usage.LimitReached(person))
  assert database.release(store, released) == Ok(usage.Done)
  assert exhausted() == Ok(False)
  assert reserve(database.fresh("r"), 179) == Ok(usage.Done)
  assert exhausted() == Ok(False)
  assert reserve(database.fresh("r"), 2) == Error(usage.LimitReached(person))
  assert reserve(database.fresh("r"), 1) == Ok(usage.Done)
  assert exhausted() == Ok(True)
}

pub fn an_unexplained_total_is_drift_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let share = database.fresh("person/p")
  assert database.reserve_shared(
      store,
      database.fresh("r"),
      budgeted(store),
      [share],
      100,
    )
    == Ok(usage.Done)
  assert database.drift_for(database, share) == []
  let assert Ok(_) = sql.bump_share_total(database, share, period, 1)
  assert database.drift_for(database, share)
    == [
      usage.ShareDrift(
        account: share,
        period:,
        used_micro: 101,
        counted_micro: 100,
      ),
    ]
  let assert Ok(_) = sql.bump_share_total(database, share, period, -1)
  assert database.drift_for(database, share) == []
}

/// Both take the totals before the budget. In another order for one of them the
/// two wait for each other.
pub fn releases_and_reservations_do_not_deadlock_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = budgeted(store)
  let person = database.fresh("person/p")
  let held = list.map(database.numbers(100), fn(_) { database.fresh("r") })
  list.each(held, fn(id) {
    assert database.reserve_shared(store, id, account, [person], 10)
      == Ok(usage.Done)
  })
  held
  |> list.flat_map(fn(id) {
    [
      fn() { database.release(store, id) },
      fn() {
        database.reserve_shared(
          store,
          database.fresh("r"),
          account,
          [person],
          7,
        )
      },
    ]
  })
  |> all_done
  assert total(database, person) == 700
}

/// The migration fills the table with this function before the triggers exist.
pub fn the_totals_of_an_older_history_are_filled_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = budgeted(store)
  let #(person, team) = #(database.fresh("person/p"), database.fresh("team/t"))
  let reserved = fn(shares: List(String), maximum: Int) -> String {
    let id = database.fresh("r")
    assert database.reserve_shared(store, id, account, shares, maximum)
      == Ok(usage.Done)
    id
  }
  let sent = fn(shares: List(String), maximum: Int) -> String {
    let id = reserved(shares, maximum)
    assert database.mark_sent(store, id) == Ok(Nil)
    id
  }
  let _ = reserved([person, team], 1)
  let _ = sent([person], 20)
  assert database.settle(store, sent([person, team], 300), 200)
    == Ok(usage.Done)
  assert database.settle(store, sent([team], 3000), 4000) == Ok(usage.Done)
  assert database.release(store, reserved([person, team], 50_000))
    == Ok(usage.Done)

  // The transaction puts the kept totals back.
  assert pog.transaction(database, fn(transaction) {
      let assert Ok(_) = sql.empty_share_totals(transaction)
      assert kept(transaction, person) == 0
      let assert Ok(_) = sql.fill_share_totals(transaction)
      Error(#(kept(transaction, person), kept(transaction, team)))
    })
    == Error(pog.TransactionRolledBack(#(221, 4201)))
}

fn kept(database: pog.Connection, share: String) -> Int {
  let assert Ok(pog.Returned(rows: [row], ..)) =
    sql.read_share_total(database, share, period)
  row.kept_micro
}
