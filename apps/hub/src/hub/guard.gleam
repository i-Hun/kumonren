//// One pass of a poller in a process of its own.

import gleam/erlang/process
import gleam/string
import wisp

/// The driver may crash on a broken connection. In a process of its own such a
/// crash costs one pass; restarts would use up the limit of the supervisor and
/// stop the hub.
pub fn run(failed: String, work: fn() -> Nil) -> Nil {
  let monitor = process.spawn_unlinked(work) |> process.monitor
  let down =
    process.new_selector()
    |> process.select_specific_monitor(monitor, fn(down) { down })
    |> process.selector_receive_forever
  case down.reason {
    process.Normal -> Nil
    reason -> wisp.log_error(failed <> ": " <> string.inspect(reason))
  }
}
