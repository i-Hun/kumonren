//// Helpers of the postgres tests: one pool, a scope of its own for each test
//// and calls through the public entry.

import envoy
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list
import gleam/option.{None}
import pog
import registry
import skill_hub
import skill_hub/database/sql
import skill_hub/fake
import storage

pub fn with_db(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("test_pool"), url, 4)
  let assert Ok(started) = pog.start(config)
  run(started.data)
  // Otherwise the pools of all tests together take every connection.
  process.send_exit(started.pid)
}

/// A scope that no other test uses.
pub fn fresh() -> String {
  "team/" <> int.to_string(int.random(1_000_000_000))
}

/// Equal texts have one card, so a test that counts cards needs its own text.
pub fn skill(scope: String) -> List(skill_hub.File) {
  [
    skill_hub.File("SKILL.md", fake.instructions),
    skill_hub.File("docs/team.md", scope),
  ]
}

pub fn save(
  store: skill_hub.Store,
  scope: String,
  version: Int,
  files: List(skill_hub.File),
) -> Result(registry.Outcome, skill_hub.Refusal) {
  skill_hub.save_draft(
    store,
    scopes: [scope],
    scope:,
    name: "month-report",
    version:,
    files:,
    seen: None,
    person: "ann",
  )
}

pub fn inspect(
  store: skill_hub.Store,
  scope: String,
  version: Int,
) -> skill_hub.Inspection {
  let assert Ok(found) =
    skill_hub.inspect(
      store,
      scopes: [scope],
      scope:,
      name: "month-report",
      version:,
    )
  found
}

pub fn step(
  store: skill_hub.Store,
  scope: String,
  version: Int,
  step: registry.Step,
) -> Result(registry.Outcome, skill_hub.Refusal) {
  skill_hub.change_state(
    store,
    scopes: [scope],
    scope:,
    name: "month-report",
    version:,
    sha256: inspect(store, scope, version).sha256,
    step:,
    person: "bob",
  )
}

pub fn read(
  store: skill_hub.Store,
  scopes: List(String),
  scope: String,
) -> Result(skill_hub.Skill, skill_hub.Refusal) {
  skill_hub.read_skill(
    store,
    scopes:,
    scope:,
    name: "month-report",
    label: "production",
  )
}

pub fn record(scope: String) -> registry.Record {
  registry.Record(scope:, kind: registry.Skill, name: "month-report")
}

pub fn label(
  database: pog.Connection,
  scope: String,
) -> Result(registry.Outcome, registry.Refusal) {
  registry.move_label(
    registry.postgres(database),
    scopes: [scope],
    record: record(scope),
    label: "production",
    version: 1,
    seen: 0,
    person: "ann",
  )
}

pub fn cards(database: pog.Connection, sha256: String) -> Int {
  let assert Ok(pog.Returned(rows: [row], ..)) =
    sql.count_cards(database, sha256)
  row.found
}

/// Version 1 is published and under the label.
pub fn in_use(database: pog.Connection, scope: String) -> Nil {
  let store = skill_hub.postgres(database)
  let assert Ok(registry.Done) = save(store, scope, 1, skill(scope))
  let assert Ok(registry.Done) = step(store, scope, 1, registry.Submit)
  let assert Ok(registry.Done) = step(store, scope, 1, registry.Publish)
  let assert Ok(registry.Done) = label(database, scope)
  Nil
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
