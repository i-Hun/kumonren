//// Copies what OpenShell decided about the connections of sandboxes to the
//// queues of `launcher/reports`, as the gate does on Kubernetes. OpenShell keeps
//// them in memory only, for as long as it runs. After a restart of the launcher
//// what OpenShell still knows is told once more.

import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/otp/actor
import gleam/otp/supervision
import gleam/string
import launcher/connect_request
import sandbox.{type Decision, type Refusal, type Seen}
import wisp

const every_ms = 5000

/// `sandbox.decisions` over the driver of the launcher. Tests pass a fake.
pub type Read =
  fn(Seen) -> Result(#(List(Decision), Seen), Refusal)

/// Where a sandbox, the host of its refused connection and the whole line about
/// it go. It never waits.
pub type Refused =
  fn(String, String, String) -> Nil

/// The same for a connection that was let through, without the line: that has
/// the whole address of a request.
pub type Passed =
  fn(String, String) -> Nil

/// Looks every five seconds and writes warnings to the log.
pub fn supervised(
  read: Read,
  refused refused: Refused,
  passed passed: Passed,
) -> supervision.ChildSpecification(Nil) {
  supervision.worker(fn() {
    start(read, wisp.log_warning, refused:, passed:, period_ms: every_ms)
  })
}

/// The first look comes at once, every next one `period_ms` after the last has
/// ended.
pub fn start(
  read: Read,
  write: fn(String) -> Nil,
  refused refused: Refused,
  passed passed: Passed,
  period_ms period_ms: Int,
) -> actor.StartResult(Nil) {
  actor.new_with_initialiser(1000, fn(tick: Subject(Nil)) {
    process.send(tick, Nil)
    actor.initialised(#(tick, sandbox.nothing_seen())) |> Ok
  })
  |> actor.on_message(fn(state, _) {
    let #(tick, seen) = state
    let seen = pass(read, write, refused, passed, seen)
    process.send_after(tick, period_ms, Nil)
    actor.continue(#(tick, seen))
  })
  |> actor.start
}

/// After a failure the next look asks for the same again.
fn pass(
  read: Read,
  write: fn(String) -> Nil,
  refused: Refused,
  passed: Passed,
  seen: Seen,
) -> Seen {
  case read(seen) {
    Ok(#(decisions, next)) -> {
      list.each(decisions, fn(decision) {
        let host = host(decision.text)
        case decision.refused {
          True -> refused(decision.sandbox, host, decision.text)
          False -> passed(decision.sandbox, host)
        }
      })
      next
    }
    Error(refusal) -> {
      write("decisions of sandboxes not read: " <> string.inspect(refusal))
      seen
    }
  }
}

/// The host of a line, with the port unless it is 443. A line is such as
/// `NET:OPEN [MED] DENIED curl(64) -> example.com:443 [policy:- ...]` or
/// `HTTP:GET [MED] DENIED curl(64) -> GET http://example.com/x [policy:- ...]`.
/// Either may come without the program and its arrow.
pub fn host(text: String) -> String {
  let words = case string.split_once(text, "-> ") {
    Ok(#(_, after)) -> string.split(after, " ")
    Error(Nil) -> string.split(text, " ") |> list.drop(3)
  }
  case string.starts_with(text, "HTTP:"), words {
    True, [_method, address, ..] -> connect_request.host_of(address)
    False, [word, ..] ->
      case string.split_once(word, ":") {
        Ok(#(host, "443")) -> host
        Ok(_) | Error(Nil) -> word
      }
    True, _ | False, [] -> "unknown"
  }
}
