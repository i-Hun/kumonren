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
