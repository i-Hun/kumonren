//// The audit trail of a reservation on a real PostgreSQL.

import audit
import gleam/dict
import gleam/list
import gleam/option.{Some}
import storage
import usage
import usage/database

pub fn a_full_turn_is_ordered_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = database.fresh("a")
  let period = "2026-12"
  let turn = database.fresh("t")
  let id = database.fresh("r")
  assert usage.set_budget(store, account:, period:, limit_micro: 1000)
    == Ok(Nil)
  assert database.reserve(store, id, turn, account, period, 300, 10_000)
    == Ok(usage.Done)
  assert database.mark_sent(store, id) == Ok(Nil)
  assert database.settle(store, id, 120) == Ok(usage.Done)
  let assert Ok(events) = audit.events(database, turn)
  assert list.map(events, fn(event) { event.event.kind })
    == ["usage.reserved", "usage.sent", "usage.settled"]
  assert list.map(events, fn(event) { event.sequence }) == [1, 2, 3]
  let assert [reserved, sent, settled] = events
  assert dict.get(reserved.event.facts, "request_id") == Ok(audit.Code(id))
  assert dict.get(reserved.event.facts, "account") == Ok(audit.Code(account))
  assert dict.get(reserved.event.facts, "maximum_micro")
    == Ok(audit.Number(300))
  assert dict.get(sent.event.facts, "request_id") == Ok(audit.Code(id))
  assert dict.get(settled.event.facts, "cost_micro") == Ok(audit.Number(120))
  assert dict.get(settled.event.facts, "maximum_micro") == Ok(audit.Number(300))
}

pub fn a_release_is_ordered_once_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = database.fresh("a")
  let period = "2026-12"
  let turn = database.fresh("t")
  let id = database.fresh("r")
  assert usage.set_budget(store, account:, period:, limit_micro: 1000)
    == Ok(Nil)
  assert database.reserve(store, id, turn, account, period, 300, 10_000)
    == Ok(usage.Done)
  assert database.release(store, id) == Ok(usage.Done)
  // The second release changes nothing, so it adds no event.
  assert database.release(store, id) == Ok(usage.Repeated)
  let assert Ok(events) = audit.events(database, turn)
  assert list.map(events, fn(event) { event.event.kind })
    == ["usage.reserved", "usage.released"]
  assert list.map(events, fn(event) { event.sequence }) == [1, 2]
}

pub fn a_refund_says_why_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = database.fresh("a")
  let period = "2026-12"
  let turn = database.fresh("t")
  let id = database.fresh("r")
  assert usage.set_budget(store, account:, period:, limit_micro: 1000)
    == Ok(Nil)
  assert database.reserve(store, id, turn, account, period, 300, 10_000)
    == Ok(usage.Done)
  assert database.mark_sent(store, id) == Ok(Nil)
  assert usage.refund(store, request_id: id, code: "no code")
    == Error(usage.Invalid("code"))
  assert usage.refund(store, request_id: id, code: "http_401") == Ok(usage.Done)
  let assert Ok([_, _, refused]) = audit.events(database, turn)
  assert refused.event
    == audit.Event(
      turn,
      "usage.refused",
      dict.from_list([
        #("request_id", audit.Code(id)),
        #("maximum_micro", audit.Number(300)),
        #("code", audit.Code("http_401")),
      ]),
    )
}

/// The price of an admitted request is recorded even when the turn ended
/// first, but an ended turn admits no new request.
pub fn an_ended_turn_settles_and_reserves_nothing_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = database.fresh("a")
  let period = "2026-12"
  let turn = database.fresh("t")
  let id = database.fresh("r")
  let unsent = database.fresh("r")
  assert usage.set_budget(store, account:, period:, limit_micro: 1000)
    == Ok(Nil)
  assert database.reserve(store, id, turn, account, period, 300, 10_000)
    == Ok(usage.Done)
  assert database.reserve(store, unsent, turn, account, period, 300, 10_000)
    == Ok(usage.Done)
  assert storage.transaction(
      database,
      on_failure: fn(failure) { failure },
      run: fn(transaction) {
        audit.record_final(
          transaction,
          audit.Event(turn, "turn.failed", dict.new()),
        )
      },
    )
    == Ok(Nil)
  assert database.mark_sent(store, id) == Ok(Nil)
  assert database.settle(store, id, 120) == Ok(usage.Done)
  assert database.release(store, unsent) == Ok(usage.Done)
  assert database.reserve(
      store,
      database.fresh("r"),
      turn,
      account,
      period,
      300,
      10_000,
    )
    == Error(usage.Failed("constraint turn_has_ended"))
  assert usage.budget(database, account:, period:)
    == Ok(
      Some(usage.Budget(
        limit_micro: 1000,
        reserved_micro: 0,
        settled_micro: 120,
      )),
    )
  // The journal of the turn ends with its final event. The money known after
  // it is a series of its own, in the order it was recorded.
  let assert Ok(journal) = audit.events(database, turn)
  assert list.map(journal, fn(event) { event.event.kind })
    == ["usage.reserved", "usage.reserved", "turn.failed"]
  assert list.map(journal, fn(event) { event.sequence }) == [1, 2, 3]
  let assert Ok(late) = audit.late_events(database, turn)
  assert list.map(late, fn(event) { event.event.kind })
    == ["usage.sent", "usage.settled", "usage.released"]
  assert list.map(late, fn(event) { event.sequence }) == [1, 2, 3]
}
