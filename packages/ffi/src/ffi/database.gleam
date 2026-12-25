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

@external(erlang, "Elixir.Ffi.Pog", "connected")
fn run_connected(work: fn(c) -> r, run: fn(fn(c) -> r) -> a) -> Result(a, Nil)
