//// The queue on a real PostgreSQL. `DATABASE_URL` must point at a disposable
//// database with every migration applied.

import envoy
import ffi
import gleam/dynamic/decode
import gleam/erlang/atom
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/otp/static_supervisor as supervisor
import gleam/string
import jobs.{type Claim, Enqueued, Repeated}
import pog
import storage

/// Pools stay open until the end of all tests, and PostgreSQL takes a hundred
/// connections.
fn pool(size: Int) -> pog.Connection {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let name = process.new_name("jobs_test")
  let assert Ok(config) = storage.pool(name, url, size)
  let assert Ok(started) = pog.start(config)
  started.data
}

fn fresh_queue() -> String {
  "q-" <> int.to_string(int.random(1_000_000_000))
}

fn add(
  db: pog.Connection,
  queue: String,
  key: String,
  attempts: Int,
) -> Result(jobs.Receipt, jobs.EnqueueRefusal) {
  jobs.enqueue(db, queue:, key:, payload: "p-" <> key, attempts:)
}

/// Starts one Oban instance in this process. Two of them are two copies of the
/// worker, so each has a name of its own.
fn start(workers: List(jobs.Worker)) -> process.Pid {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let instance = "jobs_test_" <> int.to_string(int.random(1_000_000_000))
  let assert Ok(started) =
    supervisor.new(supervisor.OneForOne)
    |> supervisor.add(jobs.supervised_as(instance, url, workers))
    |> supervisor.start
  started.pid
}

/// The next test must not meet workers of this one.
fn stop(supervisor: process.Pid) -> Nil {
  let monitor = process.monitor(supervisor)
  process.unlink(supervisor)
  process.send_abnormal_exit(supervisor, atom.create("shutdown"))
  let assert Ok(Nil) =
    process.new_selector()
    |> process.select_specific_monitor(monitor, fn(_) { Nil })
    |> process.selector_receive(within: 20_000)
  Nil
}

/// A copy that hangs in its first job and is killed. Its lease is so long that
/// it cannot record the end of the attempt: only a rescue frees the job.
fn die_in_a_job(db: pog.Connection, queue: String, attempts: Int) -> Nil {
  let inbox = process.new_subject()
  let dead =
    start([
      jobs.worker(queue:, lease_seconds: 60, idle_ms: 50, run: fn(claim) {
        process.send(inbox, claim.attempt)
        process.sleep_forever()
        jobs.done
      }),
    ])
  assert add(db, queue, "a", attempts) == Ok(Enqueued)
  assert process.receive(inbox, within: 5000) == Ok(1)
  process.unlink(dead)
  process.kill(dead)
}

fn worker(queue: String, run: fn(Claim) -> jobs.Outcome) -> jobs.Worker {
  jobs.worker(queue:, lease_seconds: 2, idle_ms: 50, run:)
}

/// State, attempt and all errors of a job.
fn stored(
  db: pog.Connection,
  queue: String,
  key: String,
) -> #(String, Int, String) {
  let row = {
    use state <- decode.field(0, decode.string)
    use attempt <- decode.field(1, decode.int)
    use errors <- decode.field(2, decode.string)
    decode.success(#(state, attempt, errors))
  }
  let assert Ok(pog.Returned(rows: [found], ..)) =
    pog.query(
      "select state::text, attempt, errors::text from jobs.oban_jobs
       where queue = $1 and args ->> 'key' = $2",
    )
    |> pog.parameter(pog.text(queue))
    |> pog.parameter(pog.text(key))
    |> pog.returning(row)
    |> pog.execute(db)
  found
}

fn state(db: pog.Connection, queue: String, key: String) -> #(String, Int) {
  let #(state, attempt, _) = stored(db, queue, key)
  #(state, attempt)
}

fn errors(db: pog.Connection, queue: String, key: String) -> String {
  stored(db, queue, key).2
}

/// How many copies of the worker took jobs of the queue.
fn copies(db: pog.Connection, queue: String) -> Int {
  let assert Ok(pog.Returned(rows: [found], ..)) =
    pog.query(
      "select count(distinct attempted_by)::integer from jobs.oban_jobs
       where queue = $1",
    )
    |> pog.parameter(pog.text(queue))
    |> pog.returning(decode.at([0], decode.int))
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

/// Waits until `check` holds, `tries` times 50 ms.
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

pub fn jobs_are_done_in_order_and_once_test() -> Nil {
  let db = pool(2)
  let queue = fresh_queue()
  assert add(db, queue, "a", 3) == Ok(Enqueued)
  assert add(db, queue, "b", 3) == Ok(Enqueued)
  assert add(db, queue, "a", 3) == Ok(Repeated)
  assert jobs.enqueue(db, queue:, key: "a", payload: "other", attempts: 3)
    == Error(jobs.KeyReused)
  let inbox = process.new_subject()
  let running =
    start([
      worker(queue, fn(claim) {
        process.send(inbox, #(claim.key, claim.payload, claim.attempt))
        jobs.done
      }),
    ])
  assert process.receive(inbox, within: 5000) == Ok(#("a", "p-a", 1))
  assert process.receive(inbox, within: 5000) == Ok(#("b", "p-b", 1))
  assert eventually(fn() { state(db, queue, "b") == #("completed", 1) }, 100)
  assert state(db, queue, "a") == #("completed", 1)
  assert add(db, queue, "a", 3) == Ok(Repeated)
  assert process.receive(inbox, within: 500) == Error(Nil)
  stop(running)
}

/// The check of ADR-0040: three writes and a job in one transaction, and the
/// process that makes them dies in the middle.
pub fn death_in_the_middle_leaves_nothing_test() -> Nil {
  let db = pool(2)
  let queue = fresh_queue()
  let keys = ["money", "event", "job"]
  let taken = process.new_subject()
  let running =
    start([
      worker(queue, fn(claim) {
        process.send(taken, claim.key)
        jobs.done
      }),
    ])
  let inside = process.new_subject()
  let caller =
    process.spawn_unlinked(fn() {
      storage.transaction(db, on_failure: fn(_) { Nil }, run: fn(tx) {
        process.send(inside, list.map(keys, add(tx, queue, _, 3)))
        process.sleep_forever()
        Ok(Nil)
      })
    })
  assert process.receive(inside, within: 1000)
    == Ok([Ok(Enqueued), Ok(Enqueued), Ok(Enqueued)])
  assert process.receive(taken, within: 500) == Error(Nil)
  process.kill(caller)
  // The same request comes again and finds nothing of the first one.
  assert list.map(keys, add(db, queue, _, 3))
    == [Ok(Enqueued), Ok(Enqueued), Ok(Enqueued)]
  assert list.map(keys, fn(_) { process.receive(taken, within: 5000) })
    == list.map(keys, Ok)
  stop(running)
}

pub fn equal_jobs_at_once_are_added_once_test() -> Nil {
  let db = pool(10)
  let queue = fresh_queue()
  let results = at_once(list.repeat(fn() { add(db, queue, "same", 3) }, 20))
  assert list.count(results, fn(result) { result == Ok(Enqueued) }) == 1
  assert list.count(results, fn(result) { result == Ok(Repeated) }) == 19
}

pub fn workers_never_share_a_job_test() -> Nil {
  let db = pool(2)
  let queue = fresh_queue()
  let keys = list.map(int.range(1, 25, [], list.prepend), int.to_string)
  let inbox = process.new_subject()
  let copy = fn(name) {
    start([
      worker(queue, fn(claim) {
        process.send(inbox, #(name, claim.key))
        process.sleep(50)
        jobs.done
      }),
    ])
  }
  let running = [copy("first"), copy("second")]
  list.each(keys, add(db, queue, _, 3))
  let taken =
    list.map(keys, fn(_) {
      let assert Ok(taken) = process.receive(inbox, within: 10_000)
      taken
    })
  assert process.receive(inbox, within: 500) == Error(Nil)
  assert list.sort(list.map(taken, fn(job) { job.1 }), string.compare)
    == list.sort(keys, string.compare)
  assert list.unique(list.map(taken, fn(job) { job.0 })) |> list.length == 2
  assert list.all(keys, fn(key) { state(db, queue, key) == #("completed", 1) })
  assert copies(db, queue) == 2
  list.each(running, stop)
}

pub fn job_of_a_dead_worker_goes_to_another_test() -> Nil {
  let db = pool(2)
  let queue = fresh_queue()
  let inbox = process.new_subject()
  die_in_a_job(db, queue, 3)
  let alive =
    start([
      worker(queue, fn(claim) {
        process.send(inbox, claim.attempt)
        jobs.done
      }),
    ])
  assert process.receive(inbox, within: 10_000) == Ok(2)
  assert eventually(fn() { state(db, queue, "a") == #("completed", 2) }, 100)
  assert errors(db, queue, "a") == "{}"
  stop(alive)
}

/// The first copy believes in a long lease and still works when the second one,
/// with a short lease, takes its job. That is a worker whose node was asleep.
pub fn late_write_of_an_old_attempt_is_refused_test() -> Nil {
  let db = pool(2)
  let queue = fresh_queue()
  let inbox = process.new_subject()
  let copy = fn(name, lease_seconds, outcome) {
    start([
      jobs.worker(queue:, lease_seconds:, idle_ms: 50, run: fn(claim) {
        let release = process.new_subject()
        process.send(inbox, #(name, claim.attempt, release))
        let _ = process.receive(release, within: 60_000)
        outcome
      }),
    ])
  }
  let first = copy("first", 60, jobs.give_up("too late"))
  assert add(db, queue, "a", 3) == Ok(Enqueued)
  let assert Ok(#("first", 1, old)) = process.receive(inbox, within: 5000)
  let second = copy("second", 4, jobs.done)
  let assert Ok(#("second", 2, new)) = process.receive(inbox, within: 10_000)
  process.send(old, Nil)
  process.sleep(500)
  assert stored(db, queue, "a") == #("executing", 2, "{}")
  process.send(new, Nil)
  assert eventually(fn() { state(db, queue, "a") == #("completed", 2) }, 100)
  assert errors(db, queue, "a") == "{}"
  list.each([first, second], stop)
}

pub fn job_that_only_dies_is_closed_test() -> Nil {
  let db = pool(2)
  let queue = fresh_queue()
  let inbox = process.new_subject()
  die_in_a_job(db, queue, 1)
  let alive =
    start([
      worker(queue, fn(claim) {
        process.send(inbox, claim.attempt)
        jobs.done
      }),
    ])
  assert eventually(fn() { state(db, queue, "a") == #("discarded", 1) }, 200)
  assert errors(db, queue, "a") == "{}"
  assert process.receive(inbox, within: 500) == Error(Nil)
  stop(alive)
}

pub fn supervised_worker_survives_crash_and_hang_test() -> Nil {
  let db = pool(2)
  let queue = fresh_queue()
  let running =
    start([
      // Three seconds for an attempt: a slow machine must not cut the crash.
      jobs.worker(queue:, lease_seconds: 4, idle_ms: 50, run: fn(claim) {
        case claim.key {
          "crash" -> panic as "a crash on purpose"
          "hang" -> process.sleep_forever()
          _ -> Nil
        }
        jobs.done
      }),
    ])
  assert add(db, queue, "crash", 1) == Ok(Enqueued)
  assert add(db, queue, "hang", 1) == Ok(Enqueued)
  assert add(db, queue, "good", 1) == Ok(Enqueued)
  assert eventually(fn() { state(db, queue, "good") == #("completed", 1) }, 200)
  assert state(db, queue, "crash") == #("discarded", 1)
  assert string.contains(errors(db, queue, "crash"), "a crash on purpose")
  assert eventually(fn() { state(db, queue, "hang") == #("discarded", 1) }, 20)
  let assert Ok(#(_, duration)) =
    string.split_once(
      errors(db, queue, "hang"),
      "Oban.TimeoutError) Ffi.Queue.Worker timed out after ",
    )
  let assert Ok(#(ms, _)) = string.split_once(duration, "ms")
  let assert Ok(limit) = int.parse(ms)
  assert limit > 0 && limit <= 3000
  stop(running)
}

pub fn retry_and_give_up_keep_their_reason_test() -> Nil {
  let db = pool(2)
  let queue = fresh_queue()
  let inbox = process.new_subject()
  let running =
    start([
      worker(queue, fn(claim) {
        process.send(inbox, #(claim.key, claim.attempt))
        case claim.key, claim.attempt {
          "busy", 1 -> jobs.retry("the desk is busy")
          "bad", _ -> jobs.give_up("the page is torn")
          "never", _ -> jobs.retry("the shop is closed")
          _, _ -> jobs.done
        }
      }),
    ])
  assert add(db, queue, "bad", 3) == Ok(Enqueued)
  assert process.receive(inbox, within: 5000) == Ok(#("bad", 1))
  assert eventually(fn() { state(db, queue, "bad") == #("cancelled", 1) }, 20)
  assert string.contains(errors(db, queue, "bad"), "the page is torn")
  assert add(db, queue, "never", 1) == Ok(Enqueued)
  assert process.receive(inbox, within: 5000) == Ok(#("never", 1))
  assert eventually(fn() { state(db, queue, "never") == #("discarded", 1) }, 20)
  assert string.contains(errors(db, queue, "never"), "the shop is closed")
  assert add(db, queue, "busy", 3) == Ok(Enqueued)
  assert process.receive(inbox, within: 5000) == Ok(#("busy", 1))
  assert process.receive(inbox, within: 1700) == Error(Nil)
  assert state(db, queue, "busy") == #("retryable", 1)
  assert string.contains(errors(db, queue, "busy"), "the desk is busy")
  assert process.receive(inbox, within: 2000) == Ok(#("busy", 2))
  assert eventually(fn() { state(db, queue, "busy") == #("completed", 2) }, 20)
  stop(running)
}

/// Oban starts on old tables too and fails later, so an update of the package
/// without its migration must be seen here.
pub fn tables_have_the_version_that_oban_needs_test() -> Nil {
  let assert Ok(pog.Returned(rows: [version], ..)) =
    pog.query("select obj_description('jobs.oban_jobs'::regclass, 'pg_class')")
    |> pog.returning(decode.at([0], decode.string))
    |> pog.execute(pool(1))
  assert version == int.to_string(ffi.queue_schema_version())
}

pub fn second_start_of_a_name_leaves_the_first_one_alone_test() -> Nil {
  let db = pool(2)
  let queue = fresh_queue()
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let name = "jobs_test_" <> int.to_string(int.random(1_000_000_000))
  let copy = fn(queue) {
    jobs.supervised_as(name, url, [worker(queue, fn(_) { jobs.done })]).start()
  }
  let assert Ok(first) = copy(queue)
  let assert Error(_) = copy(fresh_queue())
  assert add(db, queue, "a", 1) == Ok(Enqueued)
  assert eventually(fn() { state(db, queue, "a") == #("completed", 1) }, 100)
  stop(first.pid)
}

pub fn concurrent_starts_keep_the_winners_handler_test() -> Nil {
  let db = pool(2)
  let queue = fresh_queue()
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let name = "jobs_test_" <> queue
  let inbox = process.new_subject()
  let results =
    [1, 2, 3, 4, 5, 6, 7, 8]
    |> list.map(fn(id) {
      fn() {
        let w =
          worker(queue, fn(_) {
            process.send(inbox, id)
            jobs.done
          })
        case jobs.supervised_as(name, url, [w]).start() {
          Ok(started) -> {
            process.unlink(started.pid)
            Ok(#(id, started.pid))
          }
          Error(_) -> Error(Nil)
        }
      }
    })
    |> at_once
  let assert [#(winner, pid)] = list.filter_map(results, fn(x) { x })
  assert add(db, queue, "winner", 1) == Ok(Enqueued)
  assert process.receive(inbox, within: 5000) == Ok(winner)
  process.kill(pid)
}

/// A slow claim uses up the attempt before the handler can start.
pub fn expired_claim_never_reaches_the_handler_test() -> Nil {
  let db = pool(2)
  let queue = fresh_queue()
  let inbox = process.new_subject()
  let assert Ok(_) =
    pog.query(
      "create or replace function jobs.slow_claim() returns trigger language plpgsql as $$ begin perform pg_sleep(1.2); return new; end $$",
    )
    |> pog.execute(db)
  let assert Ok(_) =
    pog.query(
      "create trigger slow_claim before update on jobs.oban_jobs for each row when (new.queue = '"
      <> queue
      <> "' and new.state = 'executing' and new.attempt = 1) execute function jobs.slow_claim()",
    )
    |> pog.execute(db)
  let pid =
    start([
      worker(queue, fn(claim) {
        process.send(inbox, claim.attempt)
        jobs.done
      }),
    ])
  assert add(db, queue, "slow", 2) == Ok(Enqueued)
  let received = process.receive(inbox, within: 10_000)
  let assert Ok(_) =
    pog.query("drop trigger slow_claim on jobs.oban_jobs") |> pog.execute(db)
  let assert Ok(_) =
    pog.query("drop function jobs.slow_claim()") |> pog.execute(db)
  stop(pid)
  assert received == Ok(2)
}
