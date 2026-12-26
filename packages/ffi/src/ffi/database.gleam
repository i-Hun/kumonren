//// The part of the bridge that repairs what `pog` says about lost connections.

import gleam/result

/// The connection broke, so the outcome of the work may be unknown.
pub type Failure {
  ConnectionLost
}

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
