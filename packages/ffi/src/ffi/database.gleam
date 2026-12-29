//// The part of the bridge that repairs what `pog` says about lost connections.

import gleam/erlang/atom.{type Atom}
import gleam/option.{type Option, None, Some}
import gleam/result

/// The connection broke, so the outcome of the work may be unknown.
pub type Failure {
  ConnectionLost
}

/// One check for the lifetime of the serving VM, including processes started
/// by libraries. Connection and driver error types belong to the caller.
pub fn install_writer(name: String, check: fn(c) -> Result(Nil, e)) -> Nil {
  let _ = put(atom.create("kumonren_writer"), Some(#(name, check)))
  Nil
}

pub fn writer() -> Option(#(String, fn(c) -> Result(Nil, e))) {
  get(atom.create("kumonren_writer"), None)
}

@external(erlang, "persistent_term", "put")
fn put(key: Atom, value: a) -> Atom

@external(erlang, "persistent_term", "get")
fn get(key: Atom, otherwise: a) -> a

/// Convert only lost sockets that pog 4.1 cannot represent as a QueryError.
pub fn connected(
  work: fn(c) -> r,
  run: fn(fn(c) -> r) -> a,
) -> Result(a, Failure) {
  run_connected(work, run) |> result.replace_error(ConnectionLost)
}

/// Whether this connection of `pog` is one of a transaction that is open.
@external(erlang, "Elixir.Ffi.Pog", "joined")
pub fn joined(connection: c) -> Bool

/// Runs `work` with one connection of this pool that is not taken back after
/// five seconds, as `pog` does with its own.
pub fn held(pool: c, work: fn(c) -> r) -> Result(r, Failure) {
  run_held(pool, work) |> result.replace_error(ConnectionLost)
}

@external(erlang, "Elixir.Ffi.Pog", "held")
fn run_held(pool: c, work: fn(c) -> r) -> Result(r, Nil)

@external(erlang, "Elixir.Ffi.Pog", "connected")
fn run_connected(work: fn(c) -> r, run: fn(fn(c) -> r) -> a) -> Result(a, Nil)
