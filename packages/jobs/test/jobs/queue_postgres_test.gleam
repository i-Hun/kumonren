//// The queue on a real PostgreSQL. `DATABASE_URL` must point at a disposable
//// database with every migration applied.

import envoy
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/otp/static_supervisor as supervisor
import gleam/result
import jobs.{type Claim, Enqueued, Repeated}
import pog
import storage

fn pool() -> pog.Connection {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let name = process.new_name("jobs_test")
  let assert Ok(config) = storage.pool(name, url, 10)
  let assert Ok(started) = pog.start(config)
  started.data
}

fn fresh_queue() -> String {
  "q-" <> int.to_string(int.random(1_000_000_000))
}

fn add(db: pog.Connection, queue: String, key: String, attempts: Int) {
  jobs.enqueue(db, queue:, key:, payload: "p-" <> key, attempts:)
}

fn take(db: pog.Connection, queue: String, lease: Int) -> option.Option(Claim) {
  let assert Ok(claim) =
    jobs.claim(jobs.postgres(db), queue:, lease_seconds: lease)
  claim
}

fn state(db: pog.Connection, queue: String, key: String) -> #(String, Int) {
  let row = {
    use state <- decode.field(0, decode.string)
    use attempt <- decode.field(1, decode.int)
    decode.success(#(state, attempt))
  }
  let assert Ok(pog.Returned(rows: [found], ..)) =
    pog.query(
      "select state, attempt from jobs.job where queue = $1 and job_key = $2",
    )
    |> pog.parameter(pog.text(queue))
    |> pog.parameter(pog.text(key))
    |> pog.returning(row)
    |> pog.execute(db)
  found
}

/// Runs every job at the same time and returns all results.
fn at_once(jobs: List(fn() -> result)) -> List(result) {
  let inbox = process.new_subject()
  list.each(jobs, fn(job) { process.spawn(fn() { process.send(inbox, job()) }) })
  list.map(jobs, fn(_) {
    let assert Ok(result) = process.receive(inbox, within: 10_000)
    result
  })
}

/// Waits until `check` holds, at most five seconds.
fn eventually(check: fn() -> Bool, tries: Int) -> Bool {
  case check(), tries {
    True, _ -> True
    False, 0 -> False
    False, _ -> {
      process.sleep(50)
      eventually(check, tries - 1)
    }
  }
}

pub fn jobs_are_done_in_order_and_once_test() {
  let db = pool()
  let queue = fresh_queue()
  assert add(db, queue, "a", 3) == Ok(Enqueued)
  assert add(db, queue, "b", 3) == Ok(Enqueued)
  assert add(db, queue, "a", 3) == Ok(Repeated)
  assert jobs.enqueue(db, queue:, key: "a", payload: "other", attempts: 3)
    == Error(jobs.KeyReused)
  let assert Some(first) = take(db, queue, 30)
  let assert Some(second) = take(db, queue, 30)
  assert #(first.key, first.payload, second.key) == #("a", "p-a", "b")
  assert take(db, queue, 30) == None
  assert jobs.finish(jobs.postgres(db), first, jobs.done) == Ok(Nil)
  assert state(db, queue, "a") == #("done", 1)
  assert add(db, queue, "a", 3) == Ok(Repeated)
}

/// The check of ADR-0040: three writes and a job in one transaction, and the
/// process that makes them dies in the middle.
pub fn death_in_the_middle_leaves_nothing_test() {
  let db = pool()
  let queue = fresh_queue()
  let inside = process.new_subject()
  let caller =
    process.spawn_unlinked(fn() {
      storage.transaction(db, on_failure: fn(_) { Nil }, run: fn(tx) {
        let written = list.map(["money", "event", "job"], add(tx, queue, _, 3))
        process.send(inside, written)
        process.sleep_forever()
        Ok(Nil)
      })
    })
  assert process.receive(inside, within: 1000)
    == Ok([Ok(Enqueued), Ok(Enqueued), Ok(Enqueued)])
  assert take(db, queue, 30) == None
  process.kill(caller)
  // The same request comes again and finds nothing of the first one.
  assert list.map(["money", "event", "job"], add(db, queue, _, 3))
    == [Ok(Enqueued), Ok(Enqueued), Ok(Enqueued)]
}

pub fn equal_jobs_at_once_are_added_once_test() {
  let db = pool()
  let queue = fresh_queue()
  let results = at_once(list.repeat(fn() { add(db, queue, "same", 3) }, 20))
  assert list.count(results, fn(result) { result == Ok(Enqueued) }) == 1
  assert list.count(results, fn(result) { result == Ok(Repeated) }) == 19
}

pub fn workers_never_share_a_job_test() {
  let db = pool()
  let queue = fresh_queue()
  let keys = list.map(int.range(1, 21, [], list.prepend), int.to_string)
  list.each(keys, add(db, queue, _, 3))
  let taken =
    at_once(list.repeat(fn() { take(db, queue, 30) }, 30))
    |> option.values
    |> list.map(fn(claim) { claim.key })
  assert list.sort(taken, by_name) == list.sort(keys, by_name)
}

fn by_name(a: String, b: String) {
  int.compare(
    int.parse(a) |> result.unwrap(0),
    int.parse(b) |> result.unwrap(0),
  )
}

pub fn job_of_a_dead_worker_goes_to_another_test() {
  let db = pool()
  let store = jobs.postgres(db)
  let queue = fresh_queue()
  assert add(db, queue, "a", 3) == Ok(Enqueued)
  let assert Some(dead) = take(db, queue, 1)
  assert take(db, queue, 1) == None
  process.sleep(1100)
  let assert Some(alive) = take(db, queue, 30)
  assert alive.attempt == 2
  assert jobs.finish(store, dead, jobs.done) == Error(jobs.ClaimLost)
  assert state(db, queue, "a") == #("open", 2)
  assert jobs.finish(store, alive, jobs.done) == Ok(Nil)
  assert jobs.finish(store, alive, jobs.done) == Error(jobs.ClaimLost)
}

pub fn job_that_only_dies_is_closed_test() {
  let db = pool()
  let queue = fresh_queue()
  assert add(db, queue, "a", 1) == Ok(Enqueued)
  let assert Some(_) = take(db, queue, 1)
  process.sleep(1100)
  assert take(db, queue, 1) == None
  assert state(db, queue, "a") == #("failed", 1)
}

pub fn supervised_worker_survives_crash_and_hang_test() {
  let db = pool()
  let queue = fresh_queue()
  let run = fn(claim: Claim) {
    case claim.key {
      "crash" -> panic as "a crash on purpose"
      "hang" -> process.sleep_forever()
      _ -> Nil
    }
    jobs.done
  }
  let assert Ok(_) =
    supervisor.new(supervisor.OneForOne)
    |> supervisor.add(jobs.worker(
      jobs.postgres(db),
      queue:,
      lease_seconds: 2,
      idle_ms: 50,
      run:,
    ))
    |> supervisor.start
  assert add(db, queue, "crash", 1) == Ok(Enqueued)
  assert add(db, queue, "hang", 1) == Ok(Enqueued)
  assert add(db, queue, "good", 1) == Ok(Enqueued)
  assert eventually(fn() { state(db, queue, "good") == #("done", 1) }, 100)
  assert state(db, queue, "crash") == #("failed", 1)
  assert state(db, queue, "hang") == #("failed", 1)
}
