//// Helpers of the postgres tests: one pool, a fresh board per test and short
//// calls through the public entry.

import envoy
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list
import gleam/option
import pog
import storage
import task_assignments
import tasks
import tasks/database/sql

pub fn with_db(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("test_pool"), url, 4)
  let assert Ok(started) = pog.start(config)
  run(started.data)
  // The pools of the earlier tests would use up the connections of the server.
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

pub fn create(
  store: tasks.Store,
  board: String,
  task: String,
  parents: List(String),
) -> Result(tasks.Outcome, tasks.Refusal) {
  tasks.create(
    store,
    board_id: board,
    task_id: task,
    title: "Title",
    body: "Body",
    acceptance: task_assignments.no_review,
    parents:,
    assignee: option.None,
  )
}

/// A new task of the board, with the given parents.
pub fn task(
  store: tasks.Store,
  board: String,
  parents: List(String),
) -> String {
  let id = fresh("task")
  let assert Ok(tasks.Applied) = create(store, board, id, parents)
  id
}

pub fn reviewed(store: tasks.Store, board: String) -> String {
  let id = fresh("task")
  let assert Ok(tasks.Applied) =
    tasks.create(
      store,
      board_id: board,
      task_id: id,
      title: "Title",
      body: "Body",
      acceptance: task_assignments.needs_review,
      parents: [],
      assignee: option.None,
    )
  id
}

pub fn get(store: tasks.Store, board: String, task: String) -> tasks.Task {
  let assert Ok(found) = tasks.get(store, board_id: board, task_id: task)
  found
}

pub fn status(store: tasks.Store, board: String, task: String) -> tasks.Status {
  get(store, board, task).status
}

pub fn claim(
  store: tasks.Store,
  board: String,
  task: String,
  key: String,
) -> Result(tasks.Lease, tasks.Refusal) {
  tasks.claim(
    store,
    board_id: board,
    task_id: task,
    worker_id: "worker-1",
    claim_key: key,
    ttl_seconds: 60,
    assignee: option.None,
  )
}

/// Claims the task and returns the number of the attempt.
pub fn start(store: tasks.Store, board: String, task: String) -> Int {
  let assert Ok(lease) = claim(store, board, task, fresh("key"))
  lease.claim_no
}

pub fn finish(
  store: tasks.Store,
  board: String,
  task: String,
  claim_no: Int,
) -> Result(tasks.Outcome, tasks.Refusal) {
  tasks.finish(
    store,
    board_id: board,
    task_id: task,
    claim_no:,
    result: option.None,
  )
}

/// Claims and finishes the task.
pub fn complete(store: tasks.Store, board: String, task: String) -> Nil {
  let assert Ok(tasks.Applied) =
    finish(store, board, task, start(store, board, task))
  Nil
}

pub fn assign(
  store: tasks.Store,
  board: String,
  task: String,
  from seen: Int,
  to assignee: option.Option(String),
  acceptance acceptance: task_assignments.Acceptance,
) -> Result(tasks.Outcome, tasks.Refusal) {
  task_assignments.assign(
    store,
    board_id: board,
    task_id: task,
    seen:,
    assignee:,
    acceptance:,
  )
}

pub fn expire(database: pog.Connection, task: String) -> Nil {
  let assert Ok(pog.Returned(count: 1, ..)) = sql.expire_lease(database, task)
  Nil
}

/// Another transaction holds the row for 1.5 seconds, while `call` waits.
pub fn while_held(
  database: pog.Connection,
  task: String,
  call: fn() -> a,
) -> a {
  while_changed(
    database,
    fn(transaction) { sql.hold_task(transaction, task) },
    call,
  )
}

/// Another transaction makes a change of one row and commits it 1.5 seconds
/// later. `call` starts in between.
pub fn while_changed(
  database: pog.Connection,
  change: fn(pog.Connection) -> Result(pog.Returned(row), pog.QueryError),
  call: fn() -> a,
) -> a {
  let locked: Subject(Nil) = process.new_subject()
  process.spawn(fn() {
    pog.transaction(database, fn(transaction) {
      let assert Ok(pog.Returned(count: 1, ..)) = change(transaction)
      process.send(locked, Nil)
      process.sleep(1500)
      Ok(Nil)
    })
  })
  let assert Ok(Nil) = process.receive(locked, within: 5000)
  call()
}
