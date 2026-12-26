//// Which commits wait for the disk, on a real PostgreSQL. Only the transactions
//// that hold the row of the budget for the meter do not.

import envoy
import gleam/erlang/process
import gleam/result
import pog
import storage
import usage
import usage/db
import usage/domain
import usage/settle/postgres as settle_postgres
import usage/sql

/// One connection, so that a setting that stayed on it would be seen.
fn with_one_connection(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("test_pool"), url, 1)
  let assert Ok(started) = pog.start(config)
  run(started.data)
  process.send_exit(started.pid)
}

fn mode(db: pog.Connection) -> String {
  let assert Ok(pog.Returned(rows: [row], ..)) = sql.commit_mode(db)
  row.mode
}

/// The setting at the end of a transaction that did the step.
fn mode_after(
  db: pog.Connection,
  step: fn(pog.Connection) -> Result(done, refusal),
) -> String {
  let assert Ok(mode) =
    storage.transaction(db, on_failure: fn(_) { Nil }, run: fn(tx) {
      use _ <- result.map(step(tx) |> result.replace_error(Nil))
      mode(tx)
    })
  mode
}

pub fn only_the_meter_does_not_wait_for_the_disk_test() -> Nil {
  use db <- with_one_connection
  let store = usage.postgres(db)
  let account = db.fresh("a")
  let assert Ok(Nil) =
    usage.set_budget(store, account:, period: "all", limit_micro: 1000)
  let #(first, second, third) = #(db.fresh("r"), db.fresh("r"), db.fresh("r"))
  let reserve = fn(id) {
    mode_after(db, fn(tx) {
      db.reserve_shared(usage.admission_in(store, tx), id, account, [], 100)
    })
  }
  let mark_sent = fn(id) {
    mode_after(db, fn(tx) { db.mark_sent(usage.admission_in(store, tx), id) })
  }
  let settle = fn(id, settler) {
    let assert Ok(measured) =
      domain.measured(
        model_actual: "m",
        input_tokens: 1,
        output_tokens: 1,
        cached_input_tokens: 0,
        cache_write_tokens: 0,
        cost_micro: 40,
      )
    mode_after(db, settle_postgres.settle_in(_, id, measured, settler))
  }

  assert mode(db) == "on"
  assert reserve(first) == "off"
  assert mode(db) == "on"
  assert mark_sent(first) == "on"
  assert settle(first, settle_postgres.Meter) == "off"
  assert mode(db) == "on"

  assert reserve(second) == "off"
  assert mark_sent(second) == "on"
  assert settle(second, settle_postgres.Operator) == "on"

  // The whole steps leave nothing on the connection either.
  assert db.reserve_shared(store, third, account, [], 100) == Ok(usage.Done)
  assert mode(db) == "on"
  assert db.mark_sent(store, third) == Ok(Nil)
  assert db.settle(store, third, 40) == Ok(usage.Done)
  assert mode(db) == "on"
}

/// The meter answers with the cost, so by then the disk has it.
pub fn a_settlement_that_answers_is_on_the_disk_test() -> Nil {
  use db <- with_one_connection
  let store = usage.postgres(db)
  let account = db.fresh("a")
  let id = db.fresh("r")
  let assert Ok(Nil) =
    usage.set_budget(store, account:, period: "all", limit_micro: 1000)
  assert db.reserve_shared(store, id, account, [], 100) == Ok(usage.Done)
  assert db.mark_sent(store, id) == Ok(Nil)
  let assert Ok(pog.Returned(rows: [end], ..)) = sql.log_end(db)
  assert db.settle(store, id, 40) == Ok(usage.Done)
  let assert Ok(pog.Returned(rows: [row], ..)) =
    sql.is_on_disk(db, end.position)
  assert row.on_disk
}
