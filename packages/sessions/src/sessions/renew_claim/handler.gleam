//// Slice: an engine extends the lease of its claim.

import gleam/result
import sessions/domain
import sessions/ports.{type StoreError, type TurnStore}
import sessions/refusal.{type Refusal}

/// The request as it came; the new lease counts from now.
pub type Command {
  Command(turn_id: String, claim_number: Int, lease_seconds: Int)
}

/// A lost claim is refused. The engine then has to stop its work.
pub fn handle(store: TurnStore, command: Command) -> Result(Nil, Refusal) {
  use request <- result.try(
    domain.renew(command.turn_id, command.claim_number, command.lease_seconds)
    |> result.map_error(refusal.Rejected),
  )
  store.renew(request) |> result.map_error(store_refusal)
}

/// What a renewal may be refused with. Every other decision of the store is a
/// defect here.
pub fn store_refusal(error: StoreError) -> Refusal {
  case error {
    ports.StoreUnavailable -> refusal.TryAgain
    ports.StoreDefect(detail:) -> refusal.StoreDefect(detail)
    ports.StoreRefused(domain.NotClaimed) -> refusal.NotClaimed
    ports.StoreRefused(domain.ClaimLost) -> refusal.ClaimLost
    ports.StoreRefused(domain.TurnFinished) -> refusal.TurnFinished
    ports.StoreRefused(domain.TurnStopped) -> refusal.TurnStopped
    ports.StoreRefused(domain.UnknownTurn) -> refusal.UnknownTurn
    ports.StoreRefused(domain.UnknownMessage)
    | ports.StoreRefused(domain.TurnIdReused)
    | ports.StoreRefused(domain.ClaimFinished)
    | ports.StoreRefused(domain.SandboxBusy)
    | ports.StoreRefused(domain.UnknownSession)
    | ports.StoreRefused(domain.StopNotRequested)
    | ports.StoreRefused(domain.Retry) ->
      refusal.StoreDefect("unexpected refusal")
  }
}
