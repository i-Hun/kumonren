//// The part of the bridge that reads the clocks of Erlang.

import gleam/erlang/atom.{type Atom}

/// Milliseconds of a clock that never goes back. It counts from an arbitrary
/// point, so only a difference of two readings means anything.
pub fn monotonic_ms() -> Int {
  monotonic_time(atom.create("millisecond"))
}

@external(erlang, "erlang", "monotonic_time")
fn monotonic_time(unit: Atom) -> Int

/// The OS wall clock directly, without the VM's time correction.
pub fn wall_ms() -> Int {
  os_time(atom.create("millisecond"))
}

@external(erlang, "os", "system_time")
fn os_time(unit: Atom) -> Int
