//// Lets the requests that are open end before the hub does. A model request of
//// a turn may take minutes: its answer is paid, and another hub cannot tell for
//// long whether it still comes. An event stream of a turn needs no such care,
//// because its reader goes on at another hub.

import exception
import ffi
import gleam/erlang/process
import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/otp/supervision
import gleam/result
import hub/company
import metrics

const name = "KUMONREN_DRAIN_SECONDS"

/// Kubernetes takes a stopping pod out of its Service only after a moment.
const leaving_ms = 5000

const last_ms = 500

/// How many requests are open.
pub opaque type Open {
  Open(tally: metrics.Tally)
}

const key = "open"

/// How long a stop may wait. Without the setting it does not.
pub fn read(get: fn(String) -> Option(String)) -> Result(Int, company.Problem) {
  case get(name) {
    None | Some("") -> Ok(0)
    Some(text) ->
      case int.parse(text) {
        Ok(seconds) if seconds >= 0 && seconds <= 3600 -> Ok(seconds)
        _ -> Error(company.Invalid(name))
      }
  }
}

pub fn new() -> Open {
  Open(metrics.tally())
}

pub fn supervised(open: Open) -> supervision.ChildSpecification(Nil) {
  metrics.supervised(open.tally)
}

/// Counts a request until its answer is ready, also after a crash.
pub fn counted(open: Open, answer: fn() -> value) -> value {
  metrics.add(open.tally, key, 1)
  use <- exception.defer(fn() { metrics.add(open.tally, key, -1) })
  answer()
}

/// On a stop the VM goes on serving until no request is open, at most so long.
pub fn on_stop(open: Open, seconds: Int) -> Result(Nil, ffi.SignalFailure) {
  case seconds {
    0 -> Ok(Nil)
    _ ->
      ffi.on_sigterm(fn() { wait(open, leaving_ms:, limit_ms: seconds * 1000) })
      |> result.replace(Nil)
  }
}

pub fn wait(
  open: Open,
  leaving_ms leaving_ms: Int,
  limit_ms limit_ms: Int,
) -> Nil {
  process.sleep(int.min(leaving_ms, limit_ms))
  metrics.until_zero(open.tally, key, within_ms: limit_ms - leaving_ms)
  // The last answer may still be on its way out after its count.
  process.sleep(last_ms)
}
