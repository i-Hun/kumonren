//// Drift on a real PostgreSQL. A test changes a counter behind the API and
//// puts it back at the end.

import usage
import usage/database
import usage/sql

pub fn unexplained_debit_is_detected_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = database.fresh("a")
  let period = "2026-12"
  assert usage.set_budget(store, account:, period:, limit_micro: 1000)
    == Ok(Nil)
  assert database.drift_for(database, account) == []
  let assert Ok(_) = sql.bump_settled(database, account, period)
  let assert [entry] = database.drift_for(database, account)
  assert entry
    == usage.Drift(
      account:,
      period:,
      settled_micro: 1,
      charged_micro: 0,
      reserved_micro: 0,
      held_micro: 0,
      mismatched_requests: 0,
    )
  let assert Ok(_) = sql.restore_settled(database, account, period, 0)
  assert database.drift_for(database, account) == []
}

pub fn a_settled_request_without_a_charge_is_drift_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = database.fresh("a")
  let period = "2026-12"
  let turn = database.fresh("t")
  let id = database.fresh("r")
  let maximum = 100
  assert usage.set_budget(store, account:, period:, limit_micro: 1000)
    == Ok(Nil)
  assert database.reserve(store, id, turn, account, period, maximum, 150)
    == Ok(usage.Done)
  let assert Ok(_) = sql.set_reservation_state(database, id, "settled")
  let assert Ok(_) =
    sql.drop_reservation_hold(database, account, period, maximum)
  let assert [entry] = database.drift_for(database, account)
  // Every counter agrees with the records, and the reservation still has no
  // charge: only the mismatch count exposes it.
  assert entry
    == usage.Drift(
      account:,
      period:,
      settled_micro: 0,
      charged_micro: 0,
      reserved_micro: 0,
      held_micro: 0,
      mismatched_requests: 1,
    )
  // The missing charge still holds the maximum for the turn: 100 + 51 does
  // not fit under 150. The failed calls must not change the drift entry.
  assert database.settle(store, id, 50)
    == Error(usage.Failed("a settled reservation has no charge"))
  assert database.reserve(
      store,
      database.fresh("r"),
      turn,
      account,
      period,
      51,
      150,
    )
    == Error(usage.TurnLimitReached)
  assert database.drift_for(database, account) == [entry]
  let assert Ok(_) = sql.set_reservation_state(database, id, "released")
  assert database.drift_for(database, account) == []
}

pub fn a_charge_without_settlement_is_drift_test() -> Nil {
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
  assert database.mark_sent(store, id) == Ok(Nil)
  assert database.settle(store, id, 40) == Ok(usage.Done)
  // The charge stays, but its reservation no longer says it was settled.
  let assert Ok(_) = sql.set_reservation_state(database, id, "released")
  let assert [entry] = database.drift_for(database, account)
  assert entry
    == usage.Drift(
      account:,
      period:,
      settled_micro: 40,
      charged_micro: 40,
      reserved_micro: 0,
      held_micro: 0,
      mismatched_requests: 1,
    )
  let assert Ok(_) = sql.set_reservation_state(database, id, "settled")
  assert database.drift_for(database, account) == []
}

pub fn an_unexplained_hold_is_drift_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = database.fresh("a")
  let period = "2026-12"
  assert usage.set_budget(store, account:, period:, limit_micro: 1000)
    == Ok(Nil)
  assert database.drift_for(database, account) == []
  let assert Ok(_) = sql.bump_reserved(database, account, period)
  let assert [entry] = database.drift_for(database, account)
  assert entry
    == usage.Drift(
      account:,
      period:,
      settled_micro: 0,
      charged_micro: 0,
      reserved_micro: 1,
      held_micro: 0,
      mismatched_requests: 0,
    )
  let assert Ok(_) = sql.restore_reserved(database, account, period, 0)
  assert database.drift_for(database, account) == []
}
