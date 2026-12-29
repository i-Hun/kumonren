//// Helpers of the postgres tests: one pool, unique ids and calls through the
//// public entry with the action that most tests use.

import approvals
import approvals/database/sql
import audit
import envoy
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list
import pog
import storage

pub const arguments = "{\"to\":\"secret@example.org\"}"

pub fn with_db(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("test_pool"), url, 4)
  let assert Ok(started) = pog.start(config)
  run(started.data)
  // Each test would keep its connections, and PostgreSQL runs out of them.
  process.send_exit(started.pid)
}

pub fn fresh(prefix: String) -> String {
  prefix <> "-" <> int.to_string(int.random(1_000_000_000))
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

pub fn ask_for(
  store: approvals.Store,
  id: String,
  turn: String,
  ttl_seconds: Int,
) -> Result(approvals.Permission, approvals.Refusal) {
  approvals.request(
    store,
    mode: approvals.AlwaysAsk,
    request_id: id,
    turn_id: turn,
    tool: "mail.send",
    arguments:,
    approvers: ["ann", "bob"],
    ttl_seconds:,
  )
}

/// Stores a question that ann and bob may answer, and returns its digest.
pub fn ask(store: approvals.Store, id: String, turn: String) -> String {
  let assert Ok(approvals.Waiting(action_digest:)) =
    ask_for(store, id, turn, 600)
  action_digest
}

pub fn decide(
  store: approvals.Store,
  id: String,
  person: String,
  action_digest: String,
  decision: approvals.Decision,
) -> Result(approvals.Outcome, approvals.Refusal) {
  approvals.decide(store, request_id: id, person:, action_digest:, decision:)
}

pub fn use_it(
  store: approvals.Store,
  id: String,
  turn: String,
) -> Result(Nil, approvals.Refusal) {
  approvals.use_once(
    store,
    request_id: id,
    turn_id: turn,
    tool: "mail.send",
    arguments:,
  )
}

pub fn expire(database: pog.Connection, id: String) -> Nil {
  let assert Ok(pog.Returned(count: 1, ..)) = sql.expire_request(database, id)
  Nil
}

pub fn events(database: pog.Connection, turn: String) -> List(audit.Event) {
  let assert Ok(events) = audit.events(database, turn)
  list.map(events, fn(recorded) { recorded.event })
}

pub fn kinds(database: pog.Connection, turn: String) -> List(String) {
  list.map(events(database, turn), fn(event) { event.kind })
}

/// Another transaction holds the row for longer than `ttl_seconds: 1`, while
/// `call` waits for the lock.
pub fn while_held(database: pog.Connection, id: String, call: fn() -> a) -> a {
  let locked: Subject(Nil) = process.new_subject()
  process.spawn(fn() {
    pog.transaction(database, fn(transaction) {
      let assert Ok(pog.Returned(count: 1, ..)) =
        sql.hold_request(transaction, id)
      process.send(locked, Nil)
      process.sleep(1500)
      Ok(Nil)
    })
  })
  let assert Ok(Nil) = process.receive(locked, within: 5000)
  call()
}
