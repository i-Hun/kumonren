//// The part of the bridge that starts Oban. The types of its arguments are in
//// `ffi`, which this file cannot import.

import gleam/dynamic.{type Dynamic}
import gleam/erlang/atom.{type Atom}
import gleam/erlang/process.{type Pid, type Selector}
import gleam/erlang/reference.{type Reference}
import gleam/result
import gleam/string

/// Why Oban did not start; `reason` is what its supervisor said.
pub type StartFailure {
  NotStarted(instance: String, reason: Dynamic)
}

/// The reason alone, without the name of the instance.
pub fn start_failure_to_string(failure: StartFailure) -> String {
  let NotStarted(instance: _, reason:) = failure
  string.inspect(reason)
}

/// Links Oban to the caller. `instance` becomes an atom, so it never comes from
/// a user.
pub fn start(
  instance: String,
  database: database,
  plan: plan,
  queues: List(queue),
) -> Result(Pid, StartFailure) {
  start_oban(atom.create(instance), database, plan, queues)
  |> result.map_error(NotStarted(instance:, reason: _))
}

@external(erlang, "Elixir.Ffi.Queue", "start")
fn start_oban(
  instance: Atom,
  database: database,
  plan: plan,
  queues: List(queue),
) -> Result(Pid, Dynamic)

pub type NotificationFailure {
  NotConnected
  NotListening
}

pub fn start_notifications(
  database: database,
  application_name: String,
) -> Result(Pid, NotificationFailure) {
  connect(database, application_name) |> result.replace_error(NotConnected)
}

@external(erlang, "Elixir.Ffi.Queue", "notifications")
fn connect(database: database, application_name: String) -> Result(Pid, Dynamic)

@external(erlang, "Elixir.Ffi.Queue", "listen")
pub fn listen(
  pid: Pid,
  channel: String,
) -> Result(Reference, NotificationFailure)

/// The record Postgrex.Notifications sends to the caller of `listen`.
pub type Notification {
  Notification(pid: Pid, ref: Reference, channel: String, payload: BitArray)
}

pub fn notifications() -> Selector(Notification) {
  process.new_selector()
  |> process.select_record(atom.create("notification"), 4, notification)
}

@external(erlang, "gleam_stdlib", "identity")
fn notification(record: Dynamic) -> Notification

/// The version of its tables that this Oban expects, whatever the database has.
@external(erlang, "Elixir.Oban.Migrations.Postgres", "current_version")
pub fn schema_version() -> Int
