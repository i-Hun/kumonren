//// The report of spend that people read, on a real PostgreSQL.

import gleam/dynamic/decode
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import limit_windows
import pog
import spend_report
import storage
import usage
import usage/database

type Money {
  Money(key: String, requests: Int, settled_micro: Int, held_micro: Int)
}

/// The other tests write into the period "all", so this one has its own.
pub fn spend_is_grouped_and_kept_to_one_account_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let period = database.fresh("p")
  let account = database.fresh("a")
  let assert Ok(Nil) =
    usage.set_budget(store, account:, period:, limit_micro: 1_000_000)
  let ann = database.fresh("person/ann")
  let bob = database.fresh("person/bob")
  let team = database.fresh("team/ops")

  let send = fn(shares, maximum_micro) {
    let request = database.fresh("r")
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
    let assert Ok(Nil) = database.mark_sent(store, request)
    request
  }
  let settled = send([ann, team], 100)
  let assert Ok(usage.Done) = database.settle(store, settled, 70)
  // Sent and not settled: held at its maximum.
  let _ = send([ann], 200)
  let _ = send([bob, team], 300)

  let read = fn(of, by) {
    let assert Ok(rows) =
      spend_report.read(database, period:, since: None, of:, by:)
    // The tokens are checked apart, so that the money stays readable here.
    list.map(rows, fn(row) {
      Money(row.key, row.requests, row.settled_micro, row.held_micro)
    })
  }
  assert read(None, spend_report.ByPerson)
    == [Money(ann, 2, 70, 200), Money(bob, 1, 0, 300)]
  assert read(None, spend_report.ByTeam)
    == [Money("", 1, 0, 200), Money(team, 2, 70, 300)]
  assert read(Some(team), spend_report.ByPerson)
    == [Money(ann, 1, 70, 0), Money(bob, 1, 0, 300)]
  assert read(Some(bob), spend_report.ByModel) == [Money("chat", 1, 0, 300)]
  assert read(Some(ann), spend_report.ByModel)
    == [Money("chat", 1, 0, 200), Money("model-1", 1, 70, 0)]
  assert list.map(read(Some(ann), spend_report.ByTurn), fn(row) { row.requests })
    == [1, 1]
  let assert [Money(day, 3, 70, 500)] = read(None, spend_report.ByDay)
  assert string.length(day) == 10 && string.starts_with(day, "20")

  // By month, with the tokens of the settled request only.
  let assert Ok([row]) =
    spend_report.read(
      database,
      period:,
      since: Some(day),
      of: Some(ann),
      by: spend_report.ByMonth,
    )
  assert row.key == string.slice(day, 0, 7)
  assert #(row.requests, row.input_tokens, row.output_tokens) == #(2, 10, 20)
  // Nothing is older than a day that has not come.
  assert spend_report.read(
      database,
      period:,
      since: Some("2999-01-01"),
      of: None,
      by: spend_report.ByDay,
    )
    == Ok([])
}

/// The share that a limit of the installation adds is not one more who pays.
pub fn spend_by_account_leaves_out_the_installation_test() -> Nil {
  use database <- database.with_db
  let store = usage.postgres(database)
  let account = database.fresh("a")
  let assert Ok(Nil) =
    usage.set_budget(store, account:, period: "all", limit_micro: 1_000_000)
  let limit = fn(micro) {
    usage.set_limit(
      store,
      account: usage.installation,
      period: limit_windows.day,
      limit_micro: micro,
    )
  }
  let unrecorded = fn(rows: List(usage.Spend)) {
    case list.find(rows, fn(row) { row.key == "not recorded" }) {
      Ok(row) -> row.requests
      Error(Nil) -> 0
    }
  }
  let assert Ok(before) = usage.spend(database, usage.ByAccount)
  // So large that it stops no other test of this database.
  let assert Ok(Nil) = limit(Some(usage.max_micro))
  let request = database.fresh("r")
  let reserved = database.reserve_shared(store, request, account, [], 100)
  let assert Ok(Nil) = limit(None)
  assert reserved == Ok(usage.Done)
  let assert Ok(Nil) = database.mark_sent(store, request)

  let assert Ok(after) = usage.spend(database, usage.ByAccount)
  assert !list.any(after, fn(row) { row.key == usage.installation })
  assert unrecorded(after) == unrecorded(before) + 1
}

fn sql(database: pog.Connection, text: String, value: String) -> List(Int) {
  let assert Ok(found) =
    pog.query(text)
    |> pog.parameter(pog.text(value))
    |> pog.returning(decode.at([0], decode.int))
    |> pog.execute(database)
  found.rows
}

/// A company makes many requests, and a person has few of them.
pub fn a_report_reads_only_the_requests_that_it_counts_test() -> Nil {
  use database <- database.with_db
  let name = database.fresh("many")
  list.each(
    [
      "insert into usage.budget (account, period, limit_micro)
       values ($1, $1, 1000000) returning 1",
      "insert into usage.turn (turn_id) values ($1) returning 1",
      "insert into usage.reservation (request_id, turn_id, account, period,
         route, request_digest, price_version, maximum_micro, state)
       select $1 || n, $1, $1, $1, 'chat', 'd', 'v', 5, 'sent'
       from generate_series(1, 5000) n returning 1",
      "insert into usage.share (request_id, account)
       select $1 || n, case when n <= 3 then $1 else 'person/others' end
       from generate_series(1, 5000) n returning 1",
    ],
    sql(database, _, name),
  )
  let assert Ok(_) =
    pog.query("analyze usage.reservation, usage.share") |> pog.execute(database)
  let read = fn(of, since) {
    let assert Ok(found) = {
      use transaction <- storage.transaction(database, fn(failure) { failure })
      use rows <- result.map(spend_report.read(
        transaction,
        period: name,
        since:,
        of:,
        by: spend_report.ByDay,
      ))
      let assert [read] =
        sql(
          transaction,
          "select (seq_tup_read + coalesce(idx_tup_fetch, 0))::int
           from pg_stat_xact_user_tables
           where schemaname = 'usage' and relname = $1",
          "reservation",
        )
      // The planner looks at a few rows too.
      #(list.map(rows, fn(row) { row.requests }), read < 10)
    }
    found
  }
  assert read(Some(name), None) == #([3], True)
  // Nor does a report of everybody since a day read what was before.
  assert read(None, Some("2999-01-01")) == #([], True)
}
