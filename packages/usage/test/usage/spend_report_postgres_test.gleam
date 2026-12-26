//// The report of spend that people read, on a real PostgreSQL.

import gleam/list
import gleam/option.{None, Some}
import gleam/string
import spend_report.{Row}
import usage
import usage/db

/// The other tests write into the period "all", so this one has its own.
pub fn spend_is_grouped_and_kept_to_one_account_test() -> Nil {
  use db <- db.with_db
  let store = usage.postgres(db)
  let period = db.fresh("p")
  let account = db.fresh("a")
  let assert Ok(Nil) =
    usage.set_budget(store, account:, period:, limit_micro: 1_000_000)
  let ann = db.fresh("person/ann")
  let bob = db.fresh("person/bob")
  let team = db.fresh("team/ops")

  let send = fn(shares, maximum_micro) {
    let request = db.fresh("r")
    let assert Ok(usage.Done) =
      usage.reserve(
        store,
        request_id: request,
        turn_id: "turn-" <> request,
        account:,
        period:,
        route: "chat",
        request_digest: "sha256:" <> request,
        price_version: "v1",
        maximum_micro:,
        turn_limit_micro: 1_000_000,
        turn_request_limit: 1000,
        shares:,
      )
    let assert Ok(Nil) = db.mark_sent(store, request)
    request
  }
  let settled = send([ann, team], 100)
  let assert Ok(usage.Done) = db.settle(store, settled, 70)
  // Sent and not settled: held at its maximum.
  let _ = send([ann], 200)
  let _ = send([bob, team], 300)

  let read = fn(of, by) {
    let assert Ok(rows) = spend_report.read(db, period:, of:, by:)
    rows
  }
  assert read(None, spend_report.ByPerson)
    == [Row(ann, 2, 70, 200), Row(bob, 1, 0, 300)]
  assert read(None, spend_report.ByTeam)
    == [Row("", 1, 0, 200), Row(team, 2, 70, 300)]
  assert read(Some(team), spend_report.ByPerson)
    == [Row(ann, 1, 70, 0), Row(bob, 1, 0, 300)]
  assert read(Some(bob), spend_report.ByModel) == [Row("chat", 1, 0, 300)]
  assert read(Some(ann), spend_report.ByModel)
    == [Row("chat", 1, 0, 200), Row("model-1", 1, 70, 0)]
  assert list.map(read(Some(ann), spend_report.ByTurn), fn(row) { row.requests })
    == [1, 1]
  let assert [Row(day, 3, 70, 500)] = read(None, spend_report.ByDay)
  assert string.length(day) == 10 && string.starts_with(day, "20")
}
