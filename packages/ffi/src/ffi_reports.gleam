//// A second public file of the bridge, because `ffi` is full: what a report of
//// Erlang would print. Tests read it to know what reaches the log.

import gleam/dynamic.{type Dynamic}
import gleam/erlang/atom.{type Atom}
import gleam/erlang/process.{type Pid}
import gleam/list
import gleam/string

/// What a supervisor report of a pool of `pog` prints of the settings that it
/// starts its connections with.
pub fn pool_settings(pool: Pid) -> String {
  let #(_, linked) = process_info(pool, atom.create("links"))
  linked
  |> list.filter(fn(one) { one != process.self() })
  |> list.filter_map(child_spec(_, atom.create("connection_sup")))
  |> string.inspect
}

@external(erlang, "erlang", "process_info")
fn process_info(pid: Pid, item: Atom) -> #(Atom, List(Pid))

@external(erlang, "supervisor", "get_childspec")
fn child_spec(supervisor: Pid, child: Atom) -> Result(Dynamic, Dynamic)
