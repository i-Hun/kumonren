//// The part of the bridge that starts applications of Erlang.

import gleam/dynamic.{type Dynamic}
import gleam/erlang/atom.{type Atom}
import gleam/list
import gleam/string

/// Why an application did not start; it may be another one that it needs.
pub type Failure {
  NotStarted(application: String, reason: Dynamic)
}

/// The reason alone, without the name of the application.
pub fn failure_to_string(failure: Failure) -> String {
  let NotStarted(application: _, reason:) = failure
  string.inspect(reason)
}

/// Starts each application with all that it needs, unless it runs already.
pub fn start(names: List(String)) -> Result(Nil, Failure) {
  use name <- list.try_each(names)
  case ensure_all_started(atom.create(name)) {
    Ok(_) -> Ok(Nil)
    Error(reason) -> Error(NotStarted(application: name, reason:))
  }
}

@external(erlang, "application", "ensure_all_started")
fn ensure_all_started(application: Atom) -> Result(Dynamic, Dynamic)

/// What each connection accepted from now on may keep of bytes that its process
/// has not taken yet. A socket of Erlang also holds a buffer of its own as large
/// as the one that the system reports for this.
pub fn set_receive_buffer(bytes: Int) -> Nil {
  set_env(atom.create("kernel"), atom.create("inet_default_listen_options"), [
    #(atom.create("recbuf"), bytes),
  ])
  Nil
}

@external(erlang, "application", "set_env")
fn set_env(application: Atom, name: Atom, value: List(#(Atom, Int))) -> Dynamic
