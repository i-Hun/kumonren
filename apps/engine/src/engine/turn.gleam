//// One claimed turn, from the first model request to `finish`, `fail` or
//// `stopped`.

import agent_loop
import engine/hub_client.{type Send, type Turn}
import engine/renewal

pub type End {
  Answered
  /// The turn failed and the hub knows it.
  Failed(code: String)
  /// The hub gave the turn to another engine, or will: nothing was stored.
  ClaimLost
  /// A person stopped the turn and the hub knows that the engine stopped too.
  Stopped
  /// The hub did not confirm the end: the turn may still run there. It closes a
  /// stopped one itself when the lease ends.
  Unconfirmed
}

pub fn run(send: Send, turn: Turn, model_pause_ms: Int) -> End {
  let end = {
    use <- renewal.during(send, turn)
    work(send, turn, model_pause_ms)
  }
  case end {
    // Outside the work, so that a renewal cannot interrupt the report.
    renewal.Interrupted | renewal.Finished(Stopped) -> confirm(send, turn)
    renewal.Finished(end) -> end
  }
}

fn confirm(send: Send, turn: Turn) -> End {
  case hub_client.stopped(send, turn) {
    Ok(Nil) -> Stopped
    Error(error) -> ended_without(error, fn() { Unconfirmed })
  }
}

/// `Stopped` means here that the hub refused a request because of a stop.
fn work(send: Send, turn: Turn, model_pause_ms: Int) -> End {
  case turn.reports {
    [report_a, report_b] ->
      case
        agent_loop.compare_reports(
          hub_client.ports(send, turn, model_pause_ms),
          agent_loop.task(report_a:, report_b:),
        )
      {
        Ok(_) -> Answered
        Error(agent_loop.Refused(refusal)) ->
          Failed(agent_loop.refusal_code(refusal))
        Error(agent_loop.NotFinished(error)) ->
          // The hub refused the end, so the turn would stay open.
          ended_without(error, fn() { give_up(send, turn, "answer_refused") })
      }
    _ -> give_up(send, turn, "no_reports")
  }
}

fn give_up(send: Send, turn: Turn, code: String) -> End {
  case hub_client.fail(send, turn, code) {
    Ok(Nil) -> Failed(code)
    Error(error) -> ended_without(error, fn() { Unconfirmed })
  }
}

/// The end of a turn whose report did not succeed.
fn ended_without(
  error: agent_loop.PortError,
  otherwise refused: fn() -> End,
) -> End {
  let unavailable = agent_loop.unavailable()
  let claim_lost = agent_loop.denied("claim_lost")
  let turn_stopped = agent_loop.denied("turn_stopped")
  case error {
    _ if error == unavailable -> Unconfirmed
    _ if error == claim_lost -> ClaimLost
    _ if error == turn_stopped -> Stopped
    _ -> refused()
  }
}
