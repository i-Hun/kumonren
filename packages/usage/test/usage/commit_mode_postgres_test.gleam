//// A local meter may defer the disk wait; a synchronous replica may not.

import envoy
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/option.{None}
import gleam/result
import pog
import storage
import usage
import usage/database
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

fn mode(database: pog.Connection) -> String {
  let assert Ok(pog.Returned(rows: [row], ..)) = sql.commit_mode(database)
  row.mode
}

/// The setting at the end of a transaction that did the step.
fn mode_after(
  database: pog.Connection,
  step: fn(pog.Connection) -> Result(done, refusal),
) -> String {
  let assert Ok(mode) =
    storage.transaction(
      database,
      on_failure: fn(_) { Nil },
      run: fn(transaction) {
        use _ <- result.map(step(transaction) |> result.replace_error(Nil))
        mode(transaction)
      },
    )
  mode
}

pub fn only_a_local_meter_may_skip_the_commit_wait_test() -> Nil {
  use database <- with_one_connection
  let assert Ok(pog.Returned(rows: [synchronous], ..)) =
    pog.query("select current_setting('synchronous_standby_names') <> ''")
    |> pog.returning(decode.at([0], decode.bool))
    |> pog.execute(database)
  let baseline = mode(database)
  assert baseline == "on" || baseline == "remote_apply"
  let meter = case synchronous {
    True -> baseline
    False -> "off"
  }
  let store = usage.postgres(database)
  let account = database.fresh("a")
  let assert Ok(Nil) =
    usage.set_budget(store, account:, period: "all", limit_micro: 1000)
  let #(first, second, third) = #(
    database.fresh("r"),
    database.fresh("r"),
    database.fresh("r"),
  )
  let reserve = fn(id) {
    mode_after(database, fn(transaction) {
      database.reserve_shared(
        usage.admission_in(store, transaction, None, 0),
        id,
        account,
        [],
        100,
      )
    })
  }
  let mark_sent = fn(id) {
    mode_after(database, fn(transaction) {
      database.mark_sent(usage.admission_in(store, transaction, None, 0), id)
    })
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
    mode_after(database, settle_postgres.settle_in(_, id, measured, settler))
  }

  assert reserve(first) == meter
  assert mode(database) == baseline
  assert mark_sent(first) == baseline
  assert settle(first, settle_postgres.Meter) == meter
  assert mode(database) == baseline

  assert reserve(second) == meter
  assert mark_sent(second) == baseline
  assert settle(second, settle_postgres.Operator) == baseline

  // The whole steps leave nothing on the connection either.
  assert database.reserve_shared(store, third, account, [], 100)
    == Ok(usage.Done)
  assert mode(database) == baseline
  assert database.mark_sent(store, third) == Ok(Nil)
  assert database.settle(store, third, 40) == Ok(usage.Done)
  assert mode(database) == baseline
}

/// The meter answers with the cost, so by then the disk has it.
pub fn a_settlement_that_answers_is_on_the_disk_test() -> Nil {
  use database <- with_one_connection
  let store = usage.postgres(database)
  let account = database.fresh("a")
  let id = database.fresh("r")
  let assert Ok(Nil) =
    usage.set_budget(store, account:, period: "all", limit_micro: 1000)
  assert database.reserve_shared(store, id, account, [], 100) == Ok(usage.Done)
  assert database.mark_sent(store, id) == Ok(Nil)
  let assert Ok(pog.Returned(rows: [end], ..)) = sql.log_end(database)
  assert database.settle(store, id, 40) == Ok(usage.Done)
  let assert Ok(pog.Returned(rows: [row], ..)) =
    sql.is_on_disk(database, end.position)
  assert row.on_disk
}
