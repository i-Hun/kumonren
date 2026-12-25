//// Slice: the messages for the next model request, computed from the history,
//// or what has to be summarised before it.

import gleam/option.{type Option}
import gleam/result
import history/domain
import history/planner.{type Limits, type Plan}
import history/ports.{type HistoryStore}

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
  Rejected(domain.Invalid)
  /// The last reply still waits for tool results; no model accepts that.
  CallsOpen
  TryAgain
  Failed(detail: String)
}

/// Only plans: it neither asks a model nor records a summary.
pub fn handle(store: HistoryStore, command: Command) -> Result(Plan, Refusal) {
  use _ <- result.try(
    domain.check_turn_id(command.turn_id) |> result.map_error(Rejected),
  )
  use _ <- result.try(
    planner.check(command.limits) |> result.map_error(Rejected),
  )
  use events <- result.try(
    store.read(command.turn_id) |> result.map_error(store_refusal),
  )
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

fn store_refusal(error: ports.StoreError) -> Refusal {
  case error {
    ports.StoreUnavailable -> TryAgain
    ports.StoreDefect(detail:) -> Failed(detail)
    ports.StoreRefused(_) -> Failed("a read was refused")
  }
}
