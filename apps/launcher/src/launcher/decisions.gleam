//// Copies what OpenShell decided about the connections of sandboxes to the hub,
//// and the refused ones into the log of the launcher too. OpenShell keeps them
//// in memory only, for as long as it runs. After a restart of the launcher both
//// repeat what OpenShell still knows, as they do after a report that the hub
//// did not take.

import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/otp/actor
import gleam/otp/supervision
import gleam/string
import gleam/time/calendar
import gleam/time/timestamp
import launcher/report
import sandbox.{type Decision, type Refusal, type Seen}
import wisp

const every_ms = 5000

/// `sandbox.decisions` over the driver of the launcher. Tests pass a fake.
pub type Read =
  fn(Seen) -> Result(#(List(Decision), Seen), Refusal)

/// Sandbox and host of a refused connection.
pub type Report =
  fn(String, String) -> Result(Nil, report.Failure)

/// Where a sandbox and a host of a connection that was let through go. It
/// never waits.
pub type Passed =
  fn(String, String) -> Nil

/// Looks every five seconds and writes warnings to the log.
pub fn supervised(
  read: Read,
  report: Report,
  passed: Passed,
) -> supervision.ChildSpecification(Nil) {
  supervision.worker(fn() {
    start(read, wisp.log_warning, report, passed, period_ms: every_ms)
  })
}

/// The first look comes at once, every next one `period_ms` after the last has
/// ended.
pub fn start(
  read: Read,
  write: fn(String) -> Nil,
  report: Report,
  passed: Passed,
  period_ms period_ms: Int,
) -> actor.StartResult(Nil) {
  actor.new_with_initialiser(1000, fn(tick: Subject(Nil)) {
    process.send(tick, Nil)
    actor.initialised(#(tick, sandbox.nothing_seen())) |> Ok
  })
  |> actor.on_message(fn(state, _) {
    let #(tick, seen) = state
    let seen = pass(read, write, report, passed, seen)
    process.send_after(tick, period_ms, Nil)
    actor.continue(#(tick, seen))
  })
  |> actor.start
}

/// After a failure the next look asks for the same again.
fn pass(
  read: Read,
  write: fn(String) -> Nil,
  report: Report,
  passed: Passed,
  seen: Seen,
) -> Seen {
  case read(seen) {
    Ok(#(decisions, next)) -> {
      let told =
        list.try_each(decisions, fn(decision) {
          case decision.refused {
            False -> {
              passed(decision.sandbox, host(decision.text))
              Ok(Nil)
            }
            True -> {
              write(line(decision))
              report(decision.sandbox, host(decision.text))
            }
          }
        })
      case told {
        Ok(Nil) -> next
        Error(_) -> seen
      }
    }
    Error(refusal) -> {
      write("decisions of sandboxes not read: " <> string.inspect(refusal))
      seen
    }
  }
}

fn line(denial: Decision) -> String {
  let at =
    timestamp.from_unix_seconds_and_nanoseconds(0, denial.at)
    |> timestamp.to_rfc3339(calendar.utc_offset)
  "sandbox " <> denial.sandbox <> " denied at " <> at <> ": " <> denial.text
}

/// The host of a line such as `... -> example.com:443 [policy:- ...]`, with
/// the port unless it is 443.
pub fn host(text: String) -> String {
  case string.split_once(text, "-> ") {
    Ok(#(_, after)) -> {
      let word = case string.split_once(after, " ") {
        Ok(#(word, _)) -> word
        Error(Nil) -> after
      }
      case string.split_once(word, ":") {
        Ok(#(host, "443")) -> host
        Ok(_) | Error(Nil) -> word
      }
    }
    Error(Nil) -> "unknown"
  }
}
