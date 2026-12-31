//// On a disposable migrated cluster. Roll back the election so independent
//// queue tests can still use the database before its first hub starts.

import envoy
import ffi
import gleam/erlang/process
import gleam/result
import jobs
import jobs/leadership
import jobs/leadership/sql
import pog
import storage

pub fn only_the_lock_holder_can_advance_and_old_jobs_are_refused_test() -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("election"), url, 2)
  let assert Ok(pool) = pog.start(config)
  let assert Ok(Nil) =
    ffi.held(pool.data, fn(session) {
      let rolled_back =
        pog.transaction(session, fn(transaction) {
          let assert Ok(pog.Returned(rows: [won], ..)) =
            sql.campaign(transaction)
          assert won.epoch > 0
          let assert Ok(pog.Returned(rows: [other], ..)) =
            sql.campaign(pool.data)
          assert other.epoch == 0
          assert leadership.check_writer(transaction, won.epoch) == Ok(Nil)
          let assert Ok(_) =
            jobs.enqueue(
              transaction,
              queue: "leadership",
              key: "first",
              payload: "one",
              attempts: 1,
            )
          check_serving_hub(transaction)
          let assert Ok(_) =
            pog.query("set local application_name = 'kumonren:0'")
            |> pog.execute(transaction)
          assert jobs.enqueue(
              transaction,
              queue: "leadership",
              key: "second",
              payload: "two",
              attempts: 1,
            )
            == Error(jobs.NotEnqueued(jobs.TryAgain))
          Error(Nil)
        })
      assert rolled_back == Error(pog.TransactionRolledBack(Nil))
      unlock(session)
    })
  process.send_exit(pool.pid)
}

/// A hub that only serves requests adds jobs and leaves the rest to the leader.
fn check_serving_hub(transaction: pog.Connection) -> Nil {
  let assert Ok(_) =
    pog.query("set local application_name = 'nonode@nohost'")
    |> pog.execute(transaction)
  assert jobs.enqueue(
      transaction,
      queue: "leadership",
      key: "served",
      payload: "three",
      attempts: 1,
    )
    == Ok(jobs.Enqueued)
  let refused = fn(statement) {
    let assert Error(error) = pog.query(statement) |> pog.execute(transaction)
    storage.failure(error) == storage.Unavailable
  }
  let savepoint = fn(statement) {
    let assert Ok(_) = pog.query(statement) |> pog.execute(transaction)
    Nil
  }
  savepoint("savepoint served")
  assert refused(
    "update jobs.oban_jobs set state = 'executing' where queue = 'leadership'",
  )
  savepoint("rollback to savepoint served")
  assert refused("delete from jobs.oban_jobs where queue = 'leadership'")
  savepoint("rollback to savepoint served")
}

fn unlock(session: pog.Connection) -> Nil {
  let assert Ok(_) =
    pog.query("select pg_advisory_unlock(170219, 74)")
    |> pog.execute(session)
    |> result.map_error(storage.failure)
  Nil
}

/// A stream never campaigns. Its fence sees the transaction's own epoch and
/// refuses that same epoch as soon as its advisory lock is gone.
pub fn stream_writes_require_a_live_leader_test() -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("stream_fence"), url, 1)
  let assert Ok(pool) = pog.start(config)
  assert jobs.check_stream_writer(pool.data)
    |> result.map_error(storage.failure)
    == Error(storage.Unavailable)
  let rolled_back =
    pog.transaction(pool.data, fn(tx) {
      let assert Ok(pog.Returned(rows: [won], ..)) = sql.campaign(tx)
      assert won.epoch > 0
      assert jobs.check_stream_writer(tx) == Ok(Nil)
      unlock(tx)
      assert jobs.check_stream_writer(tx) |> result.map_error(storage.failure)
        == Error(storage.Unavailable)
      Error(Nil)
    })
  assert rolled_back == Error(pog.TransactionRolledBack(Nil))
  process.send_exit(pool.pid)
}
