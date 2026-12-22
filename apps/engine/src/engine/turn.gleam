//// One claimed turn, from the first model request to `finish` or `fail`.

import agent_loop
import engine/hub_client.{type Send, type Turn}
import gleam/result

pub type End {
  Answered
  /// The turn failed and the hub knows it.
  Failed(code: String)
  /// The hub did not confirm the end: the turn may still run there.
  Unconfirmed
}

pub fn run(send: Send, turn: Turn) -> End {
  case turn.reports {
    [report_a, report_b] ->
      case
        agent_loop.compare_reports(
          hub_client.ports(send, turn),
          agent_loop.task(report_a:, report_b:),
        )
      {
        Ok(_) -> Answered
        Error(agent_loop.Refused(refusal)) ->
          Failed(agent_loop.refusal_code(refusal))
        Error(agent_loop.NotFinished(error)) ->
          case error == agent_loop.unavailable() {
            True -> Unconfirmed
            // The hub refused the end, so the turn would run for ever.
            False -> give_up(send, turn, "answer_refused")
          }
      }
    _ -> give_up(send, turn, "no_reports")
  }
}

fn give_up(send: Send, turn: Turn, code: String) -> End {
  hub_client.fail(send, turn, code)
  |> result.replace(Failed(code))
  |> result.unwrap(Unconfirmed)
}
