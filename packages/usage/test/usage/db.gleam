//// Helpers of the postgres tests: one pool, unique ids and calls through the
//// public entry.

import envoy
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list
import gleam/option.{type Option}
import pog
import storage
import usage

pub fn with_db(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("test_pool"), url, 4)
  let assert Ok(started) = pog.start(config)
  run(started.data)
  // The pools of all tests together would pass the 100 connections of
  // PostgreSQL.
  process.send_exit(started.pid)
}

pub fn fresh(prefix: String) -> String {
  prefix <> "-" <> int.to_string(int.random(1_000_000_000))
}

pub fn numbers(count: Int) -> List(Int) {
  int.range(from: 1, to: count + 1, with: [], run: list.prepend)
  |> list.reverse
}

/// Runs every job at the same time and collects every answer.
pub fn at_once(jobs: List(fn() -> a)) -> List(a) {
  let inbox: Subject(a) = process.new_subject()
  list.each(jobs, fn(job) { process.spawn(fn() { process.send(inbox, job()) }) })
  list.map(jobs, fn(_) {
    let assert Ok(value) = process.receive(inbox, within: 20_000)
    value
  })
}

/// Runs every job, at most `callers` of them at the same time, and collects
/// every answer. With one caller for each connection nobody waits for the pool.
pub fn in_turns(jobs: List(fn() -> a), callers: Int) -> List(a) {
  list.sized_chunk(jobs, { list.length(jobs) + callers - 1 } / callers)
  |> list.map(fn(chunk) { fn() { list.map(chunk, fn(job) { job() }) } })
  |> at_once
  |> list.flatten
}

/// A reservation that the number of requests never refuses.
pub fn reserve(
  store: usage.Store,
  request_id: String,
  turn_id: String,
  account: String,
  period: String,
  maximum_micro: Int,
  turn_limit_micro: Int,
) -> Result(usage.Outcome, usage.Refusal) {
  reserve_counted(
    store,
    request_id,
    turn_id,
    account,
    period,
    maximum_micro,
    turn_limit_micro,
    1000,
  )
}

pub fn reserve_counted(
  store: usage.Store,
  request_id: String,
  turn_id: String,
  account: String,
  period: String,
  maximum_micro: Int,
  turn_limit_micro: Int,
  turn_request_limit: Int,
) -> Result(usage.Outcome, usage.Refusal) {
  usage.reserve(
    store,
    request_id:,
    turn_id:,
    account:,
    period:,
    route: "chat",
    request_digest: "sha256:" <> request_id,
    price_version: "v1",
    maximum_micro:,
    turn_limit_micro:,
    turn_request_limit:,
    shares: [],
  )
}

/// A request in a turn of its own that only the caps can refuse.
pub fn reserve_shared(
  store: usage.Store,
  request_id: String,
  account: String,
  shares: List(String),
  maximum_micro: Int,
) -> Result(usage.Outcome, usage.Refusal) {
  usage.reserve(
    store,
    request_id:,
    turn_id: "turn-" <> request_id,
    account:,
    period: "all",
    route: "chat",
    request_digest: "sha256:" <> request_id,
    price_version: "v1",
    maximum_micro:,
    turn_limit_micro: 1_000_000,
    turn_request_limit: 1000,
    shares:,
  )
}

pub fn mark_sent(
  store: usage.Store,
  request_id: String,
) -> Result(Nil, usage.Refusal) {
  usage.mark_sent(store, request_id:)
}

pub fn settle(
  store: usage.Store,
  request_id: String,
  cost_micro: Int,
) -> Result(usage.Outcome, usage.Refusal) {
  usage.settle(
    store,
    request_id:,
    model_actual: "model-1",
    input_tokens: 10,
    output_tokens: 20,
    cost_micro:,
  )
}

pub fn release(
  store: usage.Store,
  request_id: String,
) -> Result(usage.Outcome, usage.Refusal) {
  usage.release(store, request_id:)
}

pub fn budget(
  db: pog.Connection,
  account: String,
  period: String,
) -> Option(usage.Budget) {
  let assert Ok(found) = usage.budget(db, account:, period:)
  found
}

pub fn drift_for(db: pog.Connection, account: String) -> List(usage.Drift) {
  let assert Ok(drift) = usage.drift(db)
  list.filter(drift, fn(entry) { entry.account == account })
}
