//// Keeps the claim of a turn alive while the engine works on it: a model call
//// may take longer than the lease. A renewal also tells that a person stopped
//// the turn, and then the work is interrupted.

import engine/hub_client.{type Send, type Turn}
import ffi
import gleam/erlang/process.{type Pid, type Subject}
import gleam/int
import gleam/option.{type Option, None, Some}

/// How the work ended. After `Interrupted` and `ClaimLost` it was killed
/// wherever it was.
pub type Outcome(a) {
  Finished(a)
  /// A person stopped the turn before the work ended.
  Interrupted
  ClaimLost
}

type Signal(a) {
  Done(Outcome(a))
  Extended(until: Int)
}

/// Where the work of a turn runs commands, if it does.
type Place {
  InSandbox
  NoSandbox
}

/// Runs the work in a process of its own, because only that can be interrupted
/// whatever it waits for, and renews the claim in another one. Both are linked,
/// so a crash of the work ends only its worker. Both linked processes are
/// gone when this function returns. The send passed to work is for hub tools
/// only: they cannot return a lost claim as a turn end themselves.
pub fn during(
  send: Send,
  turn: Turn,
  work: fn(Send) -> a,
  handing_off: fn(a) -> Bool,
  stops: Option(process.Name(Nil)),
) -> Outcome(a) {
  let signals = process.new_subject()
  let deadline = ffi.monotonic_ms() + turn.claim_seconds * 1000
  let ready = process.new_subject()
  let renewing =
    process.spawn(fn() {
      let cancel = process.new_subject()
      let control = subscribe(cancel, stops)
      process.send(ready, cancel)
      let due = ffi.monotonic_ms() + hub_client.renew_period_ms(turn)
      renew(send, turn, signals, control, due)
    })
  let cancel = process.receive_forever(ready)
  let working =
    process.spawn(fn() {
      let result = work(tool_send(send, signals))
      process.send(signals, Done(Finished(result)))
    })
  let place = case turn.reports, turn.sandbox {
    [], Some(_) -> InSandbox
    _, _ -> NoSandbox
  }
  let outcome = await(signals, place, deadline)
  stop(working)
  // Before handing off, join any outstanding renewal rather than abandoning
  // its HTTP request. The hub also rejects late packets under the turn lock.
  case outcome {
    Finished(value) ->
      case handing_off(value) {
        True -> {
          let monitor = process.monitor(renewing)
          process.send(cancel, Nil)
          wait_for_exit(monitor)
        }
        False -> stop(renewing)
      }
    Interrupted | ClaimLost -> stop(renewing)
  }
  drain(signals)
  outcome
}

fn tool_send(send: Send, signals: Subject(Signal(a))) -> Send {
  fn(call) {
    let reply = send(call)
    case reply {
      Ok(#(409, body)) ->
        case hub_client.code_of(409, body) {
          "claim_lost" -> {
            process.send(signals, Done(ClaimLost))
            // Returning even an error would let the loop journal a report.
            // Its watcher kills this worker when the supervisor stops the loop.
            process.sleep_forever()
          }
          _ -> Nil
        }
      _ -> Nil
    }
    reply
  }
}

// Stop local work on a missed lease even when renewal is blocked.
// The launcher independently fences requests already on the wire.
fn await(
  signals: Subject(Signal(a)),
  place: Place,
  deadline: Int,
) -> Outcome(a) {
  let remaining = deadline - ffi.monotonic_ms()
  let signal = case place {
    NoSandbox -> Ok(process.receive_forever(signals))
    InSandbox if remaining <= 0 -> Error(Nil)
    InSandbox -> process.receive(signals, within: remaining)
  }
  case signal {
    Error(Nil) -> ClaimLost
    Ok(Done(outcome)) -> outcome
    Ok(Extended(until)) -> await(signals, place, until)
  }
}

fn drain(signals: Subject(Signal(a))) -> Nil {
  case process.receive(signals, within: 0) {
    Ok(_) -> drain(signals)
    Error(Nil) -> Nil
  }
}

type Control {
  Check
  Cancel
}

fn subscribe(
  cancel: Subject(Nil),
  stops: Option(process.Name(Nil)),
) -> process.Selector(Control) {
  let control =
    process.new_selector() |> process.select_map(cancel, fn(_) { Cancel })
  case stops {
    None -> control
    Some(name) ->
      case process.register(process.self(), name) {
        Ok(Nil) ->
          process.select_map(control, process.named_subject(name), fn(_) {
            Check
          })
        // A replaced worker's renewer is still exiting. Rely on the timer.
        Error(Nil) -> control
      }
  }
}

// Coalesce a burst, including hints that arrived during a previous request.
// Cancellation takes priority before putting another request on the wire.
fn due(control: process.Selector(Control), wait: Int) -> Control {
  case process.selector_receive(control, within: wait) {
    Ok(Cancel) -> Cancel
    Ok(Check) -> due(control, 0)
    Error(Nil) -> Check
  }
}

fn renew(
  send: Send,
  turn: Turn,
  signals: Subject(Signal(a)),
  control: process.Selector(Control),
  scheduled: Int,
) -> Nil {
  let wait = int.max(0, scheduled - ffi.monotonic_ms())
  case due(control, wait) {
    Cancel -> Nil
    Check -> {
      let started = ffi.monotonic_ms()
      let until = started + turn.claim_seconds * 1000
      case hub_client.renew(send, turn) {
        hub_client.Renewed -> {
          process.send(signals, Extended(until))
          let period = hub_client.renew_period_ms(turn)
          renew(send, turn, signals, control, next(started, scheduled, period))
        }
        // A lease that runs out cannot be taken back, so ask again soon.
        hub_client.RenewalUnknown -> {
          let retry = next(started, scheduled, hub_client.renew_retry_ms)
          renew(send, turn, signals, control, retry)
        }
        hub_client.Stopped -> process.send(signals, Done(Interrupted))
        hub_client.Lost -> process.send(signals, Done(ClaimLost))
      }
    }
  }
}

// An early check never postpones a renewal that was already due sooner.
fn next(started: Int, scheduled: Int, delay: Int) -> Int {
  let after = ffi.monotonic_ms() + delay
  case started < scheduled {
    True -> int.min(scheduled, after)
    False -> after
  }
}

/// Ends a linked process. It may be in the middle of a request, so it is killed.
/// Without the link the engine survives that.
pub fn stop(running: Pid) -> Nil {
  let monitor = process.monitor(running)
  process.unlink(running)
  process.kill(running)
  wait_for_exit(monitor)
}

fn wait_for_exit(monitor: process.Monitor) -> Nil {
  process.new_selector()
  |> process.select_specific_monitor(monitor, fn(_) { Nil })
  |> process.selector_receive_forever
}
