//// The loop follows its attributed requests, not any one budget window.

import usage
import usage/database
import usage_loop

pub fn holds_releases_and_charges_count_once_across_periods_test() -> Nil {
  use connection <- database.with_db
  let store = usage.postgres(connection)
  let account = database.fresh("installation")
  let loop = database.fresh("loop")
  let share = usage_loop.account(loop)
  let first = "2026-12"
  let next = "2027-01"
  let assert Ok(Nil) =
    usage.set_budget(store, account:, period: first, limit_micro: 10_000)
  let assert Ok(Nil) =
    usage.set_budget(store, account:, period: next, limit_micro: 10_000)
  let reserve = fn(id, period, shares) {
    usage.reserve(
      store,
      request_id: id,
      turn_id: "turn-" <> id,
      account:,
      period:,
      route: "chat",
      request_digest: "sha256:" <> id,
      price_version: "v1",
      maximum_micro: 3039,
      turn_limit_micro: 10_000,
      turn_request_limit: 10,
      shares:,
    )
  }
  let charge = database.fresh("request")
  let released = database.fresh("request")
  let next_charge = database.fresh("request")
  let person = database.fresh("person/p")
  let shares = [person, share]
  let used = fn() { usage_loop.used(connection, loop) }
  assert reserve(database.fresh("request"), first, [person]) == Ok(usage.Done)
  assert used() == Ok(0)
  assert reserve(charge, first, shares) == Ok(usage.Done)
  assert used() == Ok(3039)
  assert database.mark_sent(store, charge) == Ok(Nil)
  assert used() == Ok(3039)
  assert database.settle(store, charge, 120) == Ok(usage.Done)
  assert used() == Ok(120)
  assert reserve(released, next, shares) == Ok(usage.Done)
  assert used() == Ok(3159)
  assert database.release(store, released) == Ok(usage.Done)
  assert used() == Ok(120)
  assert reserve(next_charge, next, shares) == Ok(usage.Done)
  assert database.mark_sent(store, next_charge) == Ok(Nil)
  assert database.settle(store, next_charge, 120) == Ok(usage.Done)
  assert used() == Ok(240)
}
