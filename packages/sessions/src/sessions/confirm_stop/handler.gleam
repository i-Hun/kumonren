//// Slice: the engine confirms that it stopped, and the turn ends.

import gleam/result
import sessions/domain
import sessions/ports.{type StoreError, type TurnStore}

pub type Command {
  Command(turn_id: String, claim_number: Int)
}

pub type Refusal {
  Rejected(domain.Invalid)
  NotClaimed
  ClaimLost
  StopNotRequested
  TurnFinished
  UnknownTurn
  TryAgain
  StoreDefect(detail: String)
}

pub fn handle(
  store: TurnStore,
  command: Command,
) -> Result(domain.StopConfirmed, Refusal) {
  use request <- result.try(
    domain.confirm(command.turn_id, command.claim_number)
    |> result.map_error(Rejected),
  )
  store.confirm_stop(request) |> result.map_error(store_refusal)
}

fn store_refusal(error: StoreError) -> Refusal {
  case error {
    ports.StoreUnavailable -> TryAgain
    ports.StoreDefect(detail:) -> StoreDefect(detail)
    ports.StoreRefused(domain.NotClaimed) -> NotClaimed
    ports.StoreRefused(domain.ClaimLost) -> ClaimLost
    ports.StoreRefused(domain.StopNotRequested) -> StopNotRequested
    ports.StoreRefused(domain.TurnFinished) -> TurnFinished
    ports.StoreRefused(domain.UnknownTurn) -> UnknownTurn
    ports.StoreRefused(domain.UnknownMessage)
    | ports.StoreRefused(domain.TurnIdReused)
    | ports.StoreRefused(domain.ClaimFinished)
    | ports.StoreRefused(domain.SandboxBusy)
    | ports.StoreRefused(domain.UnknownSession)
    | ports.StoreRefused(domain.TurnStopped)
    | ports.StoreRefused(domain.Retry) -> StoreDefect("unexpected refusal")
  }
}
