//// How a request without a clear answer is repeated.

import agent_loop.{type PortError}
import ffi
import gleam/erlang/process
import gleam/int

/// The first pause of a repeat after no clear answer, and the longest one. Both
/// are shorter for a short lease: some tries must fit into it.
const first_pause_ms = 1000

const longest_pause_ms = 10_000

/// Calls `ask` again while no clear answer comes, for as long as a lease lasts.
pub fn while_unclear(
  ask: fn() -> Result(a, PortError),
  claim_seconds: Int,
) -> Result(a, PortError) {
  let outcome = ask()
  // The lease counts from here: a call may have waited long for no answer.
  let lease_ms = claim_seconds * 1000
  let until = ffi.monotonic_ms() + lease_ms
  let longest = int.min(longest_pause_ms, lease_ms / 10)
  let first = int.min(first_pause_ms, longest)
  repeat(outcome, ask, first, longest, until)
}

/// Sleeps this long and up to a half longer, so that the engines which a busy
/// hub refused together do not come back together.
pub fn pause(ms: Int) -> Nil {
  case ms > 0 {
    True -> process.sleep(ms + int.random(ms / 2 + 1))
    False -> Nil
  }
}

fn repeat(
  outcome: Result(a, PortError),
  ask: fn() -> Result(a, PortError),
  pause_ms: Int,
  longest_ms: Int,
  until: Int,
) -> Result(a, PortError) {
  let unclear = outcome == Error(agent_loop.unavailable())
  case unclear && ffi.monotonic_ms() < until {
    True -> {
      pause(pause_ms)
      let next_ms = int.min(pause_ms * 2, longest_ms)
      repeat(ask(), ask, next_ms, longest_ms, until)
    }
    False -> outcome
  }
}
