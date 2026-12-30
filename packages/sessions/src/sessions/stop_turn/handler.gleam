//// Slice: a person stops a turn, at any moment before its end.

import gleam/result
import sessions/adapters.{type TurnStore}
import sessions/domain
import sessions/ports.{type StoreError}
import sessions/refusal.{type Refusal}
import sessions/stop_turn/postgres

/// The session comes along, so nobody stops a turn of another one by its id.
pub type Command {
  Command(session_id: String, turn_id: String)
}

/// Stops a turn that nobody holds at once and asks the engine of any other.
pub fn handle(
  store: TurnStore,
  command: Command,
) -> Result(domain.StopOutcome, Refusal) {
  use request <- result.try(
    domain.stop(command.session_id, command.turn_id)
    |> result.map_error(refusal.Rejected),
  )
  postgres.stop(store.database, store.tell, request)
  |> result.map_error(store_refusal)
}

pub fn store_refusal(error: StoreError) -> Refusal {
  case error {
    ports.StoreUnavailable -> refusal.TryAgain
    ports.StoreDefect(detail:) -> refusal.StoreDefect(detail)
    ports.StoreRefused(domain.TurnFinished) -> refusal.TurnFinished
    ports.StoreRefused(domain.UnknownTurn) -> refusal.UnknownTurn
    ports.StoreRefused(domain.UnknownMessage)
    | ports.StoreRefused(domain.TurnIdReused)
    | ports.StoreRefused(domain.ClaimFinished)
    | ports.StoreRefused(domain.SandboxBusy)
    | ports.StoreRefused(domain.UnknownSession)
    | ports.StoreRefused(domain.NotClaimed)
    | ports.StoreRefused(domain.ClaimLost)
    | ports.StoreRefused(domain.TurnStopped)
    | ports.StoreRefused(domain.StopNotRequested)
    | ports.StoreRefused(domain.Retry) ->
      refusal.StoreDefect("unexpected refusal")
  }
}
