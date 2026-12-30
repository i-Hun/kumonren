//// Slice: the engine confirms that it stopped, and the turn ends.

import gleam/result
import sessions/adapters.{type TurnStore}
import sessions/confirm_stop/postgres
import sessions/domain
import sessions/ports.{type StoreError}
import sessions/refusal.{type Refusal}

/// The claim that was stopped. It need not be live any more.
pub type Command {
  Command(turn_id: String, claim_number: Int)
}

/// Ends a turn that a person asked to stop. Without such a wish it is
/// `StopNotRequested`.
pub fn handle(
  store: TurnStore,
  command: Command,
) -> Result(domain.StopConfirmed, Refusal) {
  use request <- result.try(
    domain.confirm(command.turn_id, command.claim_number)
    |> result.map_error(refusal.Rejected),
  )
  postgres.confirm(store.database, store.tell, request)
  |> result.map_error(store_refusal)
}

pub fn store_refusal(error: StoreError) -> Refusal {
  case error {
    ports.StoreUnavailable -> refusal.TryAgain
    ports.StoreDefect(detail:) -> refusal.StoreDefect(detail)
    ports.StoreRefused(domain.NotClaimed) -> refusal.NotClaimed
    ports.StoreRefused(domain.ClaimLost) -> refusal.ClaimLost
    ports.StoreRefused(domain.StopNotRequested) -> refusal.StopNotRequested
    ports.StoreRefused(domain.TurnFinished) -> refusal.TurnFinished
    ports.StoreRefused(domain.UnknownTurn) -> refusal.UnknownTurn
    ports.StoreRefused(domain.UnknownMessage)
    | ports.StoreRefused(domain.TurnIdReused)
    | ports.StoreRefused(domain.ClaimFinished)
    | ports.StoreRefused(domain.SandboxBusy)
    | ports.StoreRefused(domain.UnknownSession)
    | ports.StoreRefused(domain.TurnStopped)
    | ports.StoreRefused(domain.Retry) ->
      refusal.StoreDefect("unexpected refusal")
  }
}
