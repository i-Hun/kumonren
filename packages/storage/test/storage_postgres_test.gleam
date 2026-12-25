//// What a caller sees when PostgreSQL or the caller itself fails in the middle
//// of a transaction. `DATABASE_URL` must point at a disposable database.

import envoy
import ffi
import gleam/dynamic/decode
import gleam/erlang/atom
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/result
import pog
import storage.{Unavailable}

fn pool() -> pog.Connection {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let name = process.new_name("storage_test")
  let assert Ok(config) = storage.pool(name, url, 3)
  let assert Ok(started) = pog.start(config)
  started.data
}

fn number(db: pog.Connection, sql: String) -> Result(Int, storage.Failure) {
  pog.query(sql)
  |> pog.returning(decode.at([0], decode.int))
  |> pog.execute(db)
  |> result.map_error(storage.failure)
  |> result.map(fn(returned) {
    let assert [number] = returned.rows
    number
  })
}

fn in_transaction(
  db: pog.Connection,
  work: fn(pog.Connection) -> Result(value, storage.Failure),
) -> Result(value, storage.Failure) {
  storage.transaction(db, on_failure: fn(failure) { failure }, run: work)
}

/// An advisory lock lives exactly as long as its transaction.
fn take_lock(db: pog.Connection, key: Int) -> Result(Int, storage.Failure) {
  number(
    db,
    "select pg_try_advisory_xact_lock(" <> int.to_string(key) <> ")::int",
  )
}

pub fn death_of_the_caller_ends_its_transaction_test() -> Nil {
  let db = pool()
  let key = int.random(1_000_000_000)
  let inside = process.new_subject()
  let caller =
    process.spawn_unlinked(fn() {
      in_transaction(db, fn(tx) {
        process.send(inside, take_lock(tx, key))
        process.sleep_forever()
        Ok(Nil)
      })
    })
  assert process.receive(inside, within: 1000) == Ok(Ok(1))
  assert take_lock(db, key) == Ok(0)
  process.kill(caller)
  process.sleep(200)
  assert take_lock(db, key) == Ok(1)
}

/// Even a socket error during rollback must reach the caller as Unavailable.
pub fn lost_connection_never_looks_like_success_test() -> Nil {
  let db = pool()
  let outcome = process.new_subject()
  let _caller =
    process.spawn_unlinked(fn() {
      let result =
        in_transaction(db, fn(tx) {
          use backend <- result.try(number(tx, "select pg_backend_pid()"))
          let kill =
            "select pg_terminate_backend(" <> int.to_string(backend) <> ")::int"
          assert number(db, kill) == Ok(1)
          number(tx, "select 1 from pg_sleep(0.05)")
        })
      process.send(outcome, result)
    })
  assert process.receive(outcome, within: 2000) == Ok(Error(Unavailable))
  assert number(db, "select 1") == Ok(1)
}

pub fn failed_rollback_preserves_the_callback_panic_test() -> Nil {
  let db = pool()
  let caller =
    process.spawn_unlinked(fn() {
      in_transaction(db, fn(_) {
        // The pool closes the connection after five seconds.
        process.sleep(5500)
        panic as "callback failed"
      })
    })
  let monitor = process.monitor(caller)
  let assert Ok(process.ProcessDown(_, _, process.Abnormal(reason))) =
    process.new_selector()
    |> process.select_specific_monitor(monitor, fn(down) { down })
    |> process.selector_receive(8000)
  let message = decode.at([atom.create("message")], decode.string)
  assert decode.run(reason, decode.at([0], message)) == Ok("callback failed")
}

pub fn endless_transaction_is_cut_by_the_pool_test() -> Nil {
  let db = pool()
  assert in_transaction(db, number(_, "select 1 from pg_sleep(6)"))
    == Error(Unavailable)
  assert number(db, "select 1") == Ok(1)
}

pub fn statement_timeout_is_temporary_test() -> Nil {
  let result =
    in_transaction(pool(), fn(tx) {
      let assert Ok(_) =
        pog.query("set local statement_timeout = '50ms'") |> pog.execute(tx)
      number(tx, "select 1 from pg_sleep(1)")
    })
  assert result == Error(Unavailable)
}

fn small_pool() -> pog.Connection {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) =
    storage.pool(process.new_name("storage_small"), url, 1)
  let assert Ok(started) = pog.start(config)
  started.data
}

/// Each caller takes the only connection for a tenth of a second, again and
/// again, so all of them wait for the others.
pub fn a_short_peak_waits_for_a_connection_test() -> Nil {
  let db = small_pool()
  let done = process.new_subject()
  let hold = fn() {
    in_transaction(db, fn(_) {
      process.sleep(100)
      Ok(Nil)
    })
  }
  list.repeat(Nil, 5)
  |> list.each(fn(_) {
    process.spawn_unlinked(fn() {
      process.send(done, list.repeat(Nil, 7) |> list.map(fn(_) { hold() }))
    })
  })
  list.repeat(Nil, 5)
  |> list.each(fn(_) {
    assert process.receive(done, within: 20_000) == Ok(list.repeat(Ok(Nil), 7))
  })
}

pub fn a_real_overload_is_refused_within_seconds_test() -> Nil {
  let db = small_pool()
  let held = process.new_subject()
  process.spawn_unlinked(fn() {
    in_transaction(db, fn(_) {
      process.send(held, Nil)
      process.sleep(4900)
      Ok(Nil)
    })
  })
  assert process.receive(held, within: 5000) == Ok(Nil)
  let started = ffi.monotonic_ms()
  assert number(db, "select 1") == Error(Unavailable)
  assert ffi.monotonic_ms() - started < 4500
}

/// Whether the advisory lock of `key` is held by the transaction of `db`.
fn held_here(db: pog.Connection, key: Int) -> Result(Int, storage.Failure) {
  number(
    db,
    "select count(*)::int from pg_locks where locktype = 'advisory'"
      <> " and pid = pg_backend_pid() and objid = "
      <> int.to_string(key),
  )
}

pub fn a_part_of_a_transaction_undoes_only_itself_test() -> Nil {
  let db = pool()
  let #(before, part, after) = keys()
  let outcome =
    in_transaction(db, fn(tx) {
      let assert Ok(1) = take_lock(tx, before)
      let refused =
        in_transaction(tx, fn(tx) {
          let assert Ok(1) = take_lock(tx, part)
          Error(Unavailable)
        })
      assert refused == Error(Unavailable)
      // A lock goes with the part that took it, as a row does.
      assert held_here(tx, part) == Ok(0)
      assert held_here(tx, before) == Ok(1)
      let assert Ok(1) = in_transaction(tx, take_lock(_, after))
      // A part did not end the transaction around it.
      assert held_here(tx, before) == Ok(1)
      held_here(tx, after)
    })
  assert outcome == Ok(1)
}

pub fn a_failed_statement_of_a_part_leaves_the_rest_usable_test() -> Nil {
  let db = pool()
  let outcome =
    in_transaction(db, fn(tx) {
      let failed = in_transaction(tx, number(_, "select 1 / 0"))
      let assert Error(storage.Defect(_)) = failed
      number(tx, "select 7")
    })
  assert outcome == Ok(7)
}

pub fn a_long_transaction_outlives_the_limit_of_the_pool_test() -> Nil {
  let db = pool()
  let key = int.random(1_000_000_000)
  let outcome =
    storage.long_transaction(
      db,
      on_failure: fn(failure) { failure },
      run: fn(tx) {
        let assert Ok(1) = take_lock(tx, key)
        process.sleep(6000)
        let assert Ok(1) = in_transaction(tx, number(_, "select 1"))
        held_here(tx, key)
      },
    )
  assert outcome == Ok(1)
  // It has ended, and the pool has its connection back.
  assert number(db, "select 1") == Ok(1)
}

fn keys() -> #(Int, Int, Int) {
  let first = int.random(1_000_000_000)
  #(first, first + 1, first + 2)
}
