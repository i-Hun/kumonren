//// Keeps the claim of a turn alive while the engine works on it: a model call
//// may take longer than the lease. A renewal also tells that a person stopped
//// the turn, and then the work is interrupted.

import engine/hub_client.{type Send, type Turn}
import gleam/erlang/process.{type Pid, type Subject}

pub type Outcome(a) {
  Finished(a)
  /// A person stopped the turn before the work ended.
  Interrupted
}

/// Runs the work in a process of its own, because only that can be interrupted
/// whatever it waits for, and renews the claim in another one. Both are linked,
/// so they die with the engine and a crash of the work ends the engine. Both are
/// gone when this function returns.
pub fn during(send: Send, turn: Turn, work: fn() -> a) -> Outcome(a) {
  let outcomes = process.new_subject()
  let working = process.spawn(fn() { process.send(outcomes, Finished(work())) })
  let renewing = process.spawn(fn() { renew(send, turn, outcomes) })
  let outcome = process.receive_forever(outcomes)
  stop(working)
  stop(renewing)
  // The other process may have spoken too, and nobody will read it later.
  let _ = process.receive(outcomes, within: 0)
  outcome
}

/// The work goes on after a loss: the hub refuses its next request.
fn renew(send: Send, turn: Turn, outcomes: Subject(Outcome(a))) -> Nil {
  process.sleep(hub_client.renew_period_ms(turn))
  case hub_client.renew(send, turn) {
    hub_client.Renewed | hub_client.RenewalUnknown ->
      renew(send, turn, outcomes)
    hub_client.Stopped -> process.send(outcomes, Interrupted)
    hub_client.Lost -> Nil
  }
}

/// It may be in the middle of a request, so it is killed. Without the link the
/// engine survives that.
fn stop(running: Pid) -> Nil {
  let monitor = process.monitor(running)
  process.unlink(running)
  process.kill(running)
  process.new_selector()
  |> process.select_specific_monitor(monitor, fn(_) { Nil })
  |> process.selector_receive_forever
}
