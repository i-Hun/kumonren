//// The clock and the pause of the handler: a monotonic clock of the runtime
//// and the sleep of the calling process.

import ffi
import gleam/erlang/process
import models/ports

pub fn timer() -> ports.Timer {
  ports.Timer(now_ms: ffi.monotonic_ms, sleep: process.sleep)
}
