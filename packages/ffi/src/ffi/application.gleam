//// The part of the bridge that starts applications of Erlang.

import gleam/dynamic.{type Dynamic}
import gleam/erlang/atom.{type Atom}
import gleam/list
import gleam/result
import gleam/string

/// Starts each application with all that it needs, unless it runs already.
pub fn start(names: List(String)) -> Result(Nil, String) {
  use name <- list.try_each(names)
  ensure_all_started(atom.create(name)) |> result.map_error(string.inspect)
}

@external(erlang, "application", "ensure_all_started")
fn ensure_all_started(application: Atom) -> Result(Dynamic, Dynamic)
