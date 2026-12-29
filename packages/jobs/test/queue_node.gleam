//// One node of test/scenarios/queue_nodes/run.py. The script starts it as an
//// operating system process and kills it.

import audit
import envoy
import gleam/dict
import gleam/erlang/process
import gleam/int
import gleam/io
import gleam/otp/static_supervisor as supervisor
import gleam/result
import gleam/string
import jobs.{type Claim}
import pog
import storage

pub fn main() -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(queue) = envoy.get("NODE_QUEUE")
  let assert Ok(config) = storage.pool(process.new_name("queue_node"), url, 2)
  let assert Ok(started) = pog.start(config)
  let database = started.data
  case envoy.get("NODE_ROLE") {
    Ok("hold") -> request(database, queue, process.sleep_forever)
    Ok("request") -> request(database, queue, fn() { Nil })
    Ok("fill") -> fill(database, queue)
    Ok("work") -> work(database, url, queue)
    role -> panic as { "unknown role " <> string.inspect(role) }
  }
}

/// Money, an event and a job in one transaction. `pause` runs inside it.
fn request(database: pog.Connection, queue: String, pause: fn() -> Nil) -> Nil {
  let event = audit.Event(turn_id: queue, kind: "money.held", facts: dict.new())
  let assert Ok(Nil) =
    storage.transaction(
      database,
      on_failure: string.inspect,
      run: fn(transaction) {
        use _ <- result.try(
          pog.query(
            "insert into public.queue_nodes_money (turn_id) values ($1)",
          )
          |> pog.parameter(pog.text(queue))
          |> pog.execute(transaction)
          |> result.map_error(string.inspect),
        )
        use _ <- result.try(
          audit.record(transaction, event) |> result.map_error(string.inspect),
        )
        use receipt <- result.map(
          jobs.enqueue(
            transaction,
            queue:,
            key: "turn",
            payload: "",
            attempts: 3,
          )
          |> result.map_error(string.inspect),
        )
        assert receipt == jobs.Enqueued
        io.println("inside")
        pause()
      },
    )
  io.println("stored")
}

fn fill(database: pog.Connection, queue: String) -> Nil {
  let assert Ok(count) = envoy.get("NODE_JOBS") |> result.try(int.parse)
  int.range(from: 0, to: count, with: Nil, run: fn(_, number) {
    let key = int.to_string(number)
    assert jobs.enqueue(database, queue:, key:, payload: "", attempts: 3)
      == Ok(jobs.Enqueued)
    Nil
  })
  io.println("stored")
}

/// Every run leaves a row, so a job that runs twice is seen.
fn work(database: pog.Connection, url: String, queue: String) -> Nil {
  let assert Ok(name) = envoy.get("DYNO")
  let assert Ok(work_ms) = envoy.get("NODE_WORK_MS") |> result.try(int.parse)
  let run = fn(claim: Claim) {
    let assert Ok(_) =
      pog.query(
        "insert into public.queue_nodes_run (queue, job, attempt, node)
         values ($1, $2, $3, $4)",
      )
      |> pog.parameter(pog.text(queue))
      |> pog.parameter(pog.text(claim.key))
      |> pog.parameter(pog.int(claim.attempt))
      |> pog.parameter(pog.text(name))
      |> pog.execute(database)
    process.sleep(work_ms)
    jobs.done
  }
  let assert Ok(_) =
    supervisor.new(supervisor.OneForOne)
    |> supervisor.add(
      jobs.supervised(url, [
        jobs.worker(queue:, lease_seconds: 10, idle_ms: 200, run:),
      ]),
    )
    |> supervisor.start
  io.println("working")
  process.sleep_forever()
}
