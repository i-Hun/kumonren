//// Helpers of the postgres tests: one pool, a record of its own for each test
//// and calls through the public entry.

import envoy
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list
import gleam/option.{None}
import pog
import registry
import registry/domain
import storage

pub fn with_db(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("test_pool"), url, 6)
  run_on_pool(config, run)
}

/// The only connection can be occupied to force a fast checkout failure, or
/// used to exercise real write failures without changing the schema.
pub fn with_read_only_pool(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) =
    storage.fail_fast_pool(process.new_name("test_pool"), url, 1)
  run_on_pool(
    pog.connection_parameter(
      config,
      name: "default_transaction_read_only",
      value: "on",
    ),
    run,
  )
}

fn run_on_pool(config: pog.Config, run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(started) = pog.start(config)
  run(started.data)
  // Otherwise the pools of all tests together take every connection. After a
  // failed test the link does the same.
  process.send_exit(started.pid)
}

/// No pool was started: validation must finish without a connection.
pub fn unstarted_store() -> registry.Store {
  registry.postgres(pog.named_connection(process.new_name("no_registry_pool")))
}

/// A record in a scope that no other test uses.
pub fn fresh() -> registry.Record {
  registry.Record(
    scope: "team/" <> int.to_string(int.random(1_000_000_000)),
    kind: registry.Skill,
    name: "month-report",
  )
}

/// Runs every job at the same time and collects the answers in the order of
/// the jobs.
pub fn at_once(jobs: List(fn() -> a)) -> List(a) {
  let inboxes =
    list.map(jobs, fn(job) {
      let inbox: Subject(a) = process.new_subject()
      process.spawn(fn() { process.send(inbox, job()) })
      inbox
    })
  list.map(inboxes, fn(inbox) {
    let assert Ok(value) = process.receive(inbox, within: 20_000)
    value
  })
}

pub fn digest(body: String) -> String {
  let assert Ok(text) = domain.text(body)
  domain.sha256(text)
}

/// Starts a version as the owner.
pub fn start(
  store: registry.Store,
  record: registry.Record,
  version: Int,
  body: String,
) -> Result(registry.Outcome, registry.Refusal) {
  registry.save_draft(
    store,
    scopes: [record.scope],
    record:,
    version:,
    body:,
    seen: None,
    person: "ann",
  )
}

pub fn step(
  store: registry.Store,
  record: registry.Record,
  version: Int,
  body: String,
  step: registry.Step,
) -> Result(registry.Outcome, registry.Refusal) {
  registry.change_state(
    store,
    scopes: [record.scope],
    record:,
    version:,
    sha256: digest(body),
    step:,
    person: "bob",
  )
}

pub fn publish(
  store: registry.Store,
  record: registry.Record,
  version: Int,
  body: String,
) -> Nil {
  let assert Ok(registry.Done) = start(store, record, version, body)
  let assert Ok(registry.Done) =
    step(store, record, version, body, registry.Submit)
  let assert Ok(registry.Done) =
    step(store, record, version, body, registry.Publish)
  Nil
}

pub fn move(
  store: registry.Store,
  record: registry.Record,
  version: Int,
  seen: Int,
  person: String,
) -> Result(registry.Outcome, registry.Refusal) {
  registry.move_label(
    store,
    scopes: [record.scope],
    record:,
    label: "production",
    version:,
    seen:,
    person:,
  )
}

pub fn history(
  store: registry.Store,
  record: registry.Record,
) -> registry.History {
  let assert Ok(history) =
    registry.read_history(store, scopes: [record.scope], record:)
  history
}

pub fn states(
  store: registry.Store,
  record: registry.Record,
) -> List(#(Int, registry.State)) {
  list.map(history(store, record).versions, fn(version) {
    #(version.number, version.state)
  })
}

/// The label moves as version and person, the oldest first.
pub fn moves(
  store: registry.Store,
  record: registry.Record,
) -> List(#(Int, String)) {
  list.map(history(store, record).moves, fn(move) {
    #(move.version, move.moved_by)
  })
}

/// The text of a version, whatever its state.
pub fn text(
  store: registry.Store,
  record: registry.Record,
  selector: registry.Selector,
) -> Result(String, registry.Refusal) {
  case
    registry.read_version(store, scopes: [record.scope], record:, selector:)
  {
    Ok(#(_, body)) -> Ok(body)
    Error(refusal) -> Error(refusal)
  }
}
