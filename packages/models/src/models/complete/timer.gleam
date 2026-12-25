//// The clock and the pause of the handler: a monotonic clock of the runtime
//// and the sleep of the calling process.

import ffi
import gleam/erlang/process
import models/ports

/// Starts nothing: it only names the clock and the sleep.
pub fn timer() -> ports.Timer {
  ports.Timer(now_ms: ffi.monotonic_ms, sleep: process.sleep)
}
