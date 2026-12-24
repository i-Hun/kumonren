//// Copies the connections that sandboxes were refused into the log of the
//// launcher. OpenShell keeps them in memory only, for as long as it runs. After a
//// restart of the launcher the log repeats what OpenShell still knows.

import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/otp/actor
import gleam/otp/supervision
import gleam/string
import gleam/time/calendar
import gleam/time/timestamp
import sandbox.{type Denial, type Refusal, type Seen}
import wisp

const every_ms = 5000

/// `sandbox.denials` over the driver of the launcher. Tests pass a fake.
pub type Read =
  fn(Seen) -> Result(#(List(Denial), Seen), Refusal)

/// Looks every five seconds and writes warnings to the log.
pub fn supervised(read: Read) -> supervision.ChildSpecification(Nil) {
  supervision.worker(fn() { start(read, wisp.log_warning, period_ms: every_ms) })
}

/// The first look comes at once, every next one `period_ms` after the last has
/// ended.
pub fn start(
  read: Read,
  write: fn(String) -> Nil,
  period_ms period_ms: Int,
) -> actor.StartResult(Nil) {
  actor.new_with_initialiser(1000, fn(tick: Subject(Nil)) {
    process.send(tick, Nil)
    actor.initialised(#(tick, sandbox.nothing_seen())) |> Ok
  })
  |> actor.on_message(fn(state, _) {
    let #(tick, seen) = state
    let seen = pass(read, write, seen)
    process.send_after(tick, period_ms, Nil)
    actor.continue(#(tick, seen))
  })
  |> actor.start
}

/// After a failure the next look asks for the same again.
fn pass(read: Read, write: fn(String) -> Nil, seen: Seen) -> Seen {
  case read(seen) {
    Ok(#(denials, seen)) -> {
      list.each(denials, fn(denial) { write(line(denial)) })
      seen
    }
    Error(refusal) -> {
      write("denials of sandboxes not read: " <> string.inspect(refusal))
      seen
    }
  }
}

fn line(denial: Denial) -> String {
  let at =
    timestamp.from_unix_seconds_and_nanoseconds(0, denial.at)
    |> timestamp.to_rfc3339(calendar.utc_offset)
  "sandbox " <> denial.sandbox <> " denied at " <> at <> ": " <> denial.text
}
