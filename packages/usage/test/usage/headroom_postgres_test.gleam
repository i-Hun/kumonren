//// New reservations can leave spending room without holding it.

import gleam/list
import gleam/option.{None, Some}
import limit_windows
import pog
import storage
import usage
import usage/database

const advisor_maximum = 60

const lead_maximum = 70

const windows = ["all", limit_windows.day, limit_windows.month]

pub fn advisor_leaves_room_under_every_person_window_test() -> Nil {
  use db <- database.with_db
  list.each(windows, fn(window) { cap_refuses(db, "person/p", window) })
}

pub fn advisor_leaves_room_under_every_team_window_test() -> Nil {
  use db <- database.with_db
  list.each(windows, fn(window) { cap_refuses(db, "team/t", window) })
}

pub fn advisor_leaves_room_under_the_api_key_cap_test() -> Nil {
  use db <- database.with_db
  cap_refuses(db, "key/k", "all")
}

pub fn advisor_leaves_room_under_the_installation_budget_test() -> Nil {
  use db <- database.with_db
  let store = usage.postgres(db)
  let account = database.fresh("installation")
  let assert Ok(Nil) =
    usage.set_budget(store, account:, period: "all", limit_micro: 100)
  refuses(db, account, payers(), usage.BudgetExhausted, 100)
}

fn cap_refuses(db: pog.Connection, prefix: String, window: String) -> Nil {
  let store = usage.postgres(db)
  let account = database.fresh("installation")
  let cap = database.fresh(prefix)
  let assert Ok(Nil) =
    usage.set_budget(store, account:, period: "all", limit_micro: 1000)
  let assert Ok(Nil) =
    usage.set_limit(store, account: cap, period: window, limit_micro: Some(100))
  let shares = [cap, ..payers()]
  refuses(db, account, shares, usage.LimitReached(cap), 1000)
}

fn refuses(
  db: pog.Connection,
  account: String,
  shares: List(String),
  refusal: usage.Refusal,
  budget: Int,
) -> Nil {
  let store = usage.postgres(db)
  let advisor = database.fresh("advisor")
  let lead = database.fresh("lead")
  let plain = database.fresh("plain")
  assert database.reserve_shared(store, plain, account, shares, advisor_maximum)
    == Ok(usage.Done)
  assert database.release(store, plain) == Ok(usage.Done)
  assert database.reserve_shared(store, lead, account, shares, lead_maximum)
    == Ok(usage.Done)
  assert database.release(store, lead) == Ok(usage.Done)
  assert reserve(db, advisor, account, shares, lead_maximum) == Error(refusal)
  assert usage.has_reservation(db, advisor) == Ok(False)
  assert database.budget(db, account, "all") == Some(usage.Budget(budget, 0, 0))
  assert database.drift_for(db, account) == []
}

pub fn exact_fit_holds_and_charges_only_the_advisor_amount_test() -> Nil {
  use db <- database.with_db
  let store = usage.postgres(db)
  let account = database.fresh("installation")
  let prior = database.fresh("prior")
  let advisor = database.fresh("advisor")
  let lead = database.fresh("lead")
  let shares = payers()
  let limit = 10 + advisor_maximum + lead_maximum
  let assert Ok(Nil) =
    usage.set_budget(store, account:, period: "all", limit_micro: limit)
  list.each(shares, fn(share) {
    let assert Ok(Nil) =
      usage.set_limit(
        store,
        account: share,
        period: "all",
        limit_micro: Some(limit),
      )
    Nil
  })
  assert database.reserve_shared(store, prior, account, shares, 10)
    == Ok(usage.Done)
  assert database.mark_sent(store, prior) == Ok(Nil)
  assert database.settle(store, prior, 10) == Ok(usage.Done)
  assert reserve(db, advisor, account, shares, lead_maximum) == Ok(usage.Done)
  assert database.budget(db, account, "all")
    == Some(usage.Budget(limit, advisor_maximum, 10))
  assert database.reserve_shared(store, lead, account, shares, lead_maximum)
    == Ok(usage.Done)
  // Another turn may use the room; a replay does not need it back.
  assert reserve(db, advisor, account, shares, lead_maximum)
    == Ok(usage.Repeated)
  assert database.mark_sent(store, advisor) == Ok(Nil)
  assert database.settle(store, advisor, 23) == Ok(usage.Done)
  assert reserve(db, advisor, account, shares, lead_maximum)
    == Ok(usage.Repeated)
  assert database.budget(db, account, "all")
    == Some(usage.Budget(limit, lead_maximum, 33))
  list.each(shares, fn(share) {
    assert usage.account_spend(db, share, "all")
      == Ok(#(Some(limit), 33, lead_maximum))
  })
  assert database.drift_for(db, account) == []
}

fn reserve(
  db: pog.Connection,
  id: String,
  account: String,
  shares: List(String),
  payer_headroom_micro: Int,
) -> Result(usage.Outcome, usage.Refusal) {
  use transaction <- storage.transaction(db, on_failure: fn(_) {
    usage.TryAgain
  })
  database.reserve_shared(
    usage.admission_with_headroom_in(
      usage.postgres(db),
      transaction,
      None,
      payer_headroom_micro,
    ),
    id,
    account,
    shares,
    advisor_maximum,
  )
}

fn payers() -> List(String) {
  [
    database.fresh("person/p"),
    database.fresh("team/t"),
    database.fresh("key/k"),
  ]
}
