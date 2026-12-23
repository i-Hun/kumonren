//// The part of the bridge that reads the clocks of Erlang.

import gleam/erlang/atom.{type Atom}

/// Milliseconds of a clock that never goes back. It counts from an arbitrary
/// point, so only a difference of two readings means anything.
pub fn monotonic_ms() -> Int {
  monotonic_time(atom.create("millisecond"))
}

@external(erlang, "erlang", "monotonic_time")
fn monotonic_time(unit: Atom) -> Int
