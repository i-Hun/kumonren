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
