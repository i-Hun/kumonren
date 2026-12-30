//// Slice: the messages for the next model request, computed from the history,
//// or what has to be summarised before it.

import gleam/option.{type Option}
import gleam/result
import history/domain
import history/planner.{type Limits, type Plan}

/// `summary` and `exchanges` are of the session before this turn.
pub type Command {
  Command(
    turn_id: String,
    limits: Limits,
    summary: Option(String),
    said: List(String),
    exchanges: List(#(Int, List(String), String)),
  )
}

/// Why there is no plan.
pub type Refusal {
  /// The last reply still waits for tool results; no model accepts that.
  CallsOpen
}

/// Reject invalid inputs before reading the turn.
pub fn check(command: Command) -> Result(Nil, domain.Invalid) {
  use _ <- result.try(domain.check_turn_id(command.turn_id))
  planner.check(command.limits)
}

/// Only plans: it neither asks a model nor records a summary.
pub fn plan(
  events: List(domain.Recorded),
  command: Command,
) -> Result(Plan, Refusal) {
  case domain.open_calls(events) {
    [] ->
      Ok(planner.plan_session(
        events,
        command.limits,
        command.summary,
        command.said,
        command.exchanges,
      ))
    [_, ..] -> Error(CallsOpen)
  }
}
