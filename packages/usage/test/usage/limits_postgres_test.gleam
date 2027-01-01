//// Limits of people and teams and the reports, on a real PostgreSQL.

import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import limit_windows
import pog
import storage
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

fn capped(store: usage.Store, prefix: String, limit: Int) -> String {
  let cap = database.fresh(prefix)
  let assert Ok(Nil) =
    usage.set_limit(store, account: cap, period:, limit_micro: Some(limit))
  cap
}

/// One request of 100 microdollars in a turn of its own.
fn spend_100(
  store: usage.Store,
  account: String,
  shares: List(String),
) -> Result(usage.Outcome, usage.Refusal) {
  database.reserve_shared(store, database.fresh("r"), account, shares, 100)
}

pub fn every_cap_acts_on_its_own_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = budgeted(store)

  let person = capped(store, "person/p", 100)
  let team = capped(store, "team/t", 1000)
  let assert Ok(usage.Done) = spend_100(store, account, [team, person])
  assert spend_100(store, account, [person, team])
    == Error(usage.LimitReached(person))

  let rich = capped(store, "person/p", 1000)
  let poor = capped(store, "team/t", 100)
  let assert Ok(usage.Done) = spend_100(store, account, [rich, poor])
  assert spend_100(store, account, [rich, poor])
    == Error(usage.LimitReached(poor))

  // What one person spent does not count for another.
  let other = capped(store, "person/p", 100)
  let assert Ok(usage.Done) = spend_100(store, account, [other])

  // Both are spent: the first account in order is named.
  assert spend_100(store, account, [poor, person])
    == Error(usage.LimitReached(person))
}

/// Nobody names the installation as a share: its limit counts every request.
pub fn a_day_limit_of_the_installation_counts_every_request_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = budgeted(store)
  let limit = fn(micro) {
    usage.set_limit(
      store,
      account: usage.installation,
      period: limit_windows.day,
      limit_micro: micro,
    )
  }
  let assert Ok(Nil) = limit(Some(150))
  let assert Ok(usage.Done) = spend_100(store, account, [])
  let refused = spend_100(store, account, [database.fresh("person/p")])
  // The limit would stop the other tests of this database.
  let assert Ok(Nil) = limit(None)
  assert refused == Error(usage.LimitReached(usage.installation))
  assert spend_100(store, account, []) == Ok(usage.Done)
}

/// Settlement locks the totals of the shares by the bytes of their accounts.
/// A reservation in another order can deadlock with it, so it must take the
/// total of the installation before the one of a person.
pub fn a_reservation_locks_the_totals_by_account_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = budgeted(store)
  let person = capped(store, "person/p", 1000)
  let limit = fn(micro) {
    usage.set_limit(
      store,
      account: usage.installation,
      period: limit_windows.day,
      limit_micro: micro,
    )
  }
  // So large that it stops no other test of this database.
  let assert Ok(Nil) = limit(Some(usage.max_micro))
  // Both totals must be there to be locked.
  let assert Ok(usage.Done) = spend_100(store, account, [person])

  let held = process.new_subject()
  let reserved = process.new_subject()
  let other = process.new_subject()
  process.spawn(fn() {
    let release = process.new_subject()
    let assert Ok(Nil) =
      storage.transaction(
        database,
        on_failure: fn(failure) { failure },
        run: fn(transaction) {
          let assert Ok(_) =
            sql.bump_share_total(transaction, usage.installation, period, 0)
          process.send(held, release)
          let assert Ok(Nil) = process.receive(release, within: 10_000)
          Ok(Nil)
        },
      )
  })
  let assert Ok(release) = process.receive(held, within: 5000)
  process.spawn(fn() {
    process.send(reserved, spend_100(store, account, [person]))
  })
  assert process.receive(reserved, within: 300) == Error(Nil)
  // The waiting reservation must not hold the total of the person.
  process.spawn(fn() {
    let bumped = sql.bump_share_total(database, person, period, 0)
    process.send(other, bumped)
  })
  let free = process.receive(other, within: 2000)
  process.send(release, Nil)
  let answer = process.receive(reserved, within: 5000)
  let assert Ok(Nil) = limit(None)
  let assert Ok(Ok(_)) = free
  assert answer == Ok(Ok(usage.Done))
}

pub fn a_removed_limit_no_longer_acts_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = budgeted(store)
  let person = capped(store, "person/p", 0)
  assert spend_100(store, account, [person])
    == Error(usage.LimitReached(person))
  let assert Ok(Nil) =
    usage.set_limit(store, account: person, period:, limit_micro: None)
  let assert Ok(usage.Done) = spend_100(store, account, [person])
  let assert Ok(limits) = usage.limits(database)
  assert !list.any(limits, fn(limit) { limit.account == person })
}

pub fn a_limit_is_listed_and_checked_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let person = capped(store, "person/p", 7)
  let assert Ok(limits) = usage.limits(database)
  assert list.contains(limits, usage.Limit(person, period, 7))
  assert usage.set_limit(store, account: person, period:, limit_micro: Some(-1))
    == Error(usage.Invalid("limit_micro"))
  assert spend_100(store, budgeted(store), ["bad share"])
    == Error(usage.Invalid("share"))
}

/// Counted as the limit itself counts it, in one period.
pub fn what_a_limit_has_left_is_told_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = budgeted(store)
  let key = capped(store, "key/k", 1000)
  let unused = capped(store, "key/k", 5)
  let without = database.fresh("key/k")
  let id = database.fresh("r")
  let assert Ok(usage.Done) =
    database.reserve_shared(store, id, account, [key], 100)
  let assert Ok(usage.Done) = spend_100(store, account, [key, without])
  let assert Ok(Nil) = database.mark_sent(store, id)
  let assert Ok(usage.Done) = database.settle(store, id, 30)
  let assert Ok(used) = usage.used(database, [unused, key, without], period)
  assert list.length(used) == 2
  assert list.contains(used, #(key, 1000, 130))
  assert list.contains(used, #(unused, 5, 0))
  assert usage.used(database, [key], "another") == Ok([])
}

pub fn what_one_account_spent_is_told_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = budgeted(store)
  let person = capped(store, "person/p", 1000)
  let without = database.fresh("person/p")
  let id = database.fresh("r")
  let assert Ok(usage.Done) =
    database.reserve_shared(store, id, account, [person], 100)
  let assert Ok(usage.Done) = spend_100(store, account, [person, without])
  let assert Ok(Nil) = database.mark_sent(store, id)
  let assert Ok(usage.Done) = database.settle(store, id, 30)
  assert usage.account_spend(database, person, period)
    == Ok(#(Some(1000), 30, 100))
  assert usage.account_spend(database, without, period) == Ok(#(None, 0, 100))
  assert usage.account_spend(database, person, "another") == Ok(#(None, 0, 0))
}

/// The limit and what it is for are written together or not at all.
pub fn a_limit_goes_with_the_transaction_of_the_caller_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let key = database.fresh("key/k")
  let assert Error(pog.TransactionRolledBack("changed my mind")) =
    pog.transaction(database, fn(transaction) {
      let assert Ok(Nil) =
        usage.set_limit(
          usage.limits_in(store, transaction),
          account: key,
          period:,
          limit_micro: Some(1),
        )
      assert usage.used(transaction, [key], period) == Ok([#(key, 1, 0)])
      Error("changed my mind")
    })
  assert usage.used(database, [key], period) == Ok([])
}

pub fn a_settled_request_frees_the_difference_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = budgeted(store)
  let person = capped(store, "person/p", 150)
  let id = database.fresh("r")
  let assert Ok(usage.Done) =
    database.reserve_shared(store, id, account, [person], 100)
  assert database.reserve_shared(
      store,
      database.fresh("r"),
      account,
      [person],
      100,
    )
    == Error(usage.LimitReached(person))
  let assert Ok(Nil) = database.mark_sent(store, id)
  let assert Ok(usage.Done) = database.settle(store, id, 50)
  let assert Ok(usage.Done) = spend_100(store, account, [person])
  Nil
}

pub fn a_replay_does_not_rewrite_shares_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = budgeted(store)
  let id = database.fresh("r")
  let first = capped(store, "person/p", 100)
  let second = capped(store, "person/p", 100)
  let assert Ok(usage.Done) =
    database.reserve_shared(store, id, account, [first], 100)
  assert database.reserve_shared(store, id, account, [second], 100)
    == Ok(usage.Repeated)
  let assert Ok(usage.Done) = spend_100(store, account, [second])
  Nil
}

pub fn ten_reservations_of_three_fit_under_a_cap_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = budgeted(store)
  let person = capped(store, "person/p", 300)
  let results =
    database.numbers(10)
    |> list.map(fn(_) { fn() { spend_100(store, account, [person]) } })
    |> database.at_once
  assert list.count(results, fn(result) { result == Ok(usage.Done) }) == 3
  assert list.count(results, fn(result) {
      result == Error(usage.LimitReached(person))
    })
    == 7
}

pub fn spend_is_reported_by_account_model_and_turn_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = budgeted(store)
  let person = database.fresh("person/p")
  let team = database.fresh("team/t")
  let turn = database.fresh("t")
  let model = database.fresh("model")
  let #(settled, sent, released, reserved, refused) = #(
    database.fresh("r"),
    database.fresh("r"),
    database.fresh("r"),
    database.fresh("r"),
    database.fresh("r"),
  )
  list.each([settled, sent, released, reserved, refused], fn(id) {
    let assert Ok(usage.Done) =
      usage.reserve(
        store,
        request_id: id,
        turn_id: turn,
        account:,
        period:,
        route: model <> "-route",
        request_digest: "sha256:" <> id,
        price_version: "v1",
        maximum_micro: 100,
        turn_limit_micro: 1000,
        turn_request_limit: 10,
        shares: [person, team],
      )
  })
  let assert Ok(Nil) = database.mark_sent(store, settled)
  let assert Ok(usage.Done) =
    usage.settle(
      store,
      request_id: settled,
      model_actual: model,
      input_tokens: 1,
      output_tokens: 1,
      cost_micro: 40,
      cached_input_tokens: 0,
      cache_write_tokens: 0,
    )
  let assert Ok(usage.Repeated) =
    usage.settle(
      store,
      request_id: settled,
      model_actual: model,
      input_tokens: 1,
      output_tokens: 1,
      cost_micro: 40,
      cached_input_tokens: 0,
      cache_write_tokens: 0,
    )
  let assert Ok(Nil) = database.mark_sent(store, sent)
  let assert Ok(usage.Done) = database.release(store, released)
  let assert Ok(Nil) = database.mark_sent(store, refused)
  let assert Ok(usage.Done) = database.refund(store, refused)
  // The limits of the person and the team have that money again.
  assert usage.account_spend(database, person, period) == Ok(#(None, 40, 200))

  let row = fn(by, key) {
    let assert Ok(rows) = usage.spend(database, by)
    list.filter(rows, fn(row: usage.Spend) { row.key == key })
  }
  assert row(usage.ByAccount, person) == [usage.Spend(person, 2, 40, 100)]
  assert row(usage.ByAccount, team) == [usage.Spend(team, 2, 40, 100)]
  assert row(usage.ByTurn, turn) == [usage.Spend(turn, 2, 40, 100)]
  assert row(usage.ByModel, model) == [usage.Spend(model, 1, 40, 0)]
  assert row(usage.ByModel, model <> "-route")
    == [usage.Spend(model <> "-route", 1, 0, 100)]

  let assert Ok(unsettled) = usage.unsettled(database)
  let assert [found] =
    list.filter(unsettled, fn(entry) { entry.turn_id == turn })
  assert found.request_id == sent
  assert found.route == model <> "-route"
  assert found.maximum_micro == 100
  assert found.age_seconds >= 0
}

pub fn spend_without_a_share_is_not_recorded_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = budgeted(store)
  let id = database.fresh("r")
  let assert Ok(usage.Done) =
    database.reserve_shared(store, id, account, [], 100)
  let assert Ok(Nil) = database.mark_sent(store, id)
  let assert Ok(rows) = usage.spend(database, usage.ByAccount)
  assert list.any(rows, fn(row) {
    row.key == "not recorded" && row.requests >= 1
  })
}
