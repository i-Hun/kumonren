//// Keeps the claim of a turn alive while the engine works on it: a model call
//// may take longer than the lease.

import engine/hub_client.{type Send, type Turn}
import gleam/erlang/process.{type Pid}

/// Runs the work and renews the claim beside it. The process is linked, so it
/// dies with the engine, and it is gone when this function returns.
pub fn during(send: Send, turn: Turn, work: fn() -> a) -> a {
  let renewing = process.spawn(fn() { renew(send, turn) })
  let result = work()
  stop(renewing)
  result
}

/// The work goes on after a loss: the hub refuses its next request.
fn renew(send: Send, turn: Turn) -> Nil {
  process.sleep(hub_client.renew_period_ms(turn))
  case hub_client.renew(send, turn) {
    hub_client.Renewed | hub_client.RenewalUnknown -> renew(send, turn)
    hub_client.Lost -> Nil
  }
}

/// It may be in the middle of a request, so it is killed. Without the link the
/// engine survives that.
fn stop(renewing: Pid) -> Nil {
  let monitor = process.monitor(renewing)
  process.unlink(renewing)
  process.kill(renewing)
  process.new_selector()
  |> process.select_specific_monitor(monitor, fn(_) { Nil })
  |> process.selector_receive_forever
}
