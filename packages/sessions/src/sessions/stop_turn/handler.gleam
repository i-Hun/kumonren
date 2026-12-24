//// Slice: a person stops a turn, at any moment before its end.

import gleam/result
import sessions/domain
import sessions/ports.{type StoreError, type TurnStore}

pub type Command {
  Command(session_id: String, turn_id: String)
}

pub type Refusal {
  Rejected(domain.Invalid)
  TurnFinished
  UnknownTurn
  TryAgain
  StoreDefect(detail: String)
}

pub fn handle(
  store: TurnStore,
  command: Command,
) -> Result(domain.StopOutcome, Refusal) {
  use request <- result.try(
    domain.stop(command.session_id, command.turn_id)
    |> result.map_error(Rejected),
  )
  store.stop(request) |> result.map_error(store_refusal)
}

fn store_refusal(error: StoreError) -> Refusal {
  case error {
    ports.StoreUnavailable -> TryAgain
    ports.StoreDefect(detail:) -> StoreDefect(detail)
    ports.StoreRefused(domain.TurnFinished) -> TurnFinished
    ports.StoreRefused(domain.UnknownTurn) -> UnknownTurn
    ports.StoreRefused(domain.UnknownMessage)
    | ports.StoreRefused(domain.TurnIdReused)
    | ports.StoreRefused(domain.ClaimFinished)
    | ports.StoreRefused(domain.SandboxBusy)
    | ports.StoreRefused(domain.UnknownSession)
    | ports.StoreRefused(domain.NotClaimed)
    | ports.StoreRefused(domain.ClaimLost)
    | ports.StoreRefused(domain.TurnStopped)
    | ports.StoreRefused(domain.StopNotRequested)
    | ports.StoreRefused(domain.Retry) -> StoreDefect("unexpected refusal")
  }
}
