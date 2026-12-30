//// Helpers of the postgres tests: one pool, a team of its own for each test
//// and calls through the public entry.

import envoy
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list
import gleam/option.{type Option, Some}
import pog
import rights
import rights/database/sql
import storage

/// Validation must finish without trying to look up this unstarted pool.
pub fn disconnected() -> rights.Store {
  rights.postgres(pog.named_connection(process.new_name("unstarted_rights")))
}

/// A live pool with no connections yields a typed checkout failure.
pub fn with_unavailable(run: fn(rights.Store) -> Nil) -> Nil {
  let config =
    pog.default_config(process.new_name("unavailable_rights"))
    |> pog.port(0)
    |> pog.pool_size(0)
    |> pog.queue_target(10)
    |> pog.queue_interval(20)
  let assert Ok(started) = pog.start(config)
  run(rights.postgres(started.data))
  process.send_exit(started.pid)
}

/// Starts without an administrator: the tests share one company, so they also
/// must not run at the same time.
pub fn with_db(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("test_pool"), url, 6)
  let assert Ok(started) = pog.start(config)
  let assert Ok(_) = sql.dismiss_administrators(started.data)
  run(started.data)
  // Otherwise the pools of all tests together take every connection. After a
  // failed test the link does the same.
  process.send_exit(started.pid)
}

/// The name of a team that no other test uses.
pub fn fresh() -> String {
  "t-" <> int.to_string(int.random(1_000_000_000))
}

/// An identity that cannot share persisted roles with another test.
pub fn uuid(database: pog.Connection) -> String {
  let assert Ok(pog.Returned(rows: [row], ..)) = sql.fresh_uuid(database)
  row.id
}

/// `eve` is the administrator, `ann` leads the new team.
pub fn team_of_ann(store: rights.Store) -> String {
  initial_team(store, name: fresh(), administrator: "eve", lead: "ann")
}

pub fn initial_team(
  store: rights.Store,
  name name: String,
  administrator administrator: String,
  lead lead: String,
) -> String {
  let assert Ok(rights.Done) =
    rights.first_administrator(store, person: administrator)
  let assert Ok(rights.Done) =
    rights.create_team(store, team: name, person: administrator)
  let scope = "team/" <> name
  let assert Ok(rights.Done) =
    change(store, scope, lead, Some(rights.Lead), 0, administrator)
  scope
}

pub fn change(
  store: rights.Store,
  scope: String,
  member: String,
  role: Option(rights.Role),
  seen: Int,
  person: String,
) -> Result(rights.Outcome, rights.Refusal) {
  rights.change_role(store, scope:, member:, role:, seen:, person:)
}

pub fn check(
  store: rights.Store,
  person: String,
  action: rights.Action,
  scope: String,
) -> Result(Nil, rights.Refusal) {
  rights.check(store, person:, action:, scope:)
}

/// The changes as member, role and person, as the administrator sees them.
pub fn roles(
  store: rights.Store,
  scope: String,
) -> List(#(String, Option(rights.Role), String)) {
  let assert Ok(changes) = rights.list_roles(store, scope:, person: "eve")
  list.map(changes, fn(change) {
    #(change.member, change.role, change.changed_by)
  })
}

/// Runs a job in another process; its answer comes to the inbox.
pub fn start(job: fn() -> a) -> Subject(a) {
  let inbox = process.new_subject()
  process.spawn(fn() { process.send(inbox, job()) })
  inbox
}

pub fn answer(inbox: Subject(a)) -> a {
  let assert Ok(value) = process.receive(inbox, within: 20_000)
  value
}

/// Runs every job at the same time and collects the answers in the order of
/// the jobs.
pub fn at_once(jobs: List(fn() -> a)) -> List(a) {
  list.map(jobs, start) |> list.map(answer)
}
