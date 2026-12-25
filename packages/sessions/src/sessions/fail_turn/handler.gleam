//// Slice: fail a claimed turn with a code.

import gleam/result
import sessions/domain
import sessions/ports.{type StoreError, type TurnStore}
import sessions/refusal.{type Refusal}

/// The request as it came. `code` is a short word, never a text of the model.
pub type Command {
  Command(turn_id: String, claim_number: Int, code: String)
}

/// Ends the turn while the claim is live. A repeat with the same code is no
/// error.
pub fn handle(
  store: TurnStore,
  command: Command,
) -> Result(domain.Failed, Refusal) {
  use request <- result.try(
    domain.fail(command.turn_id, command.claim_number, command.code)
    |> result.map_error(refusal.Rejected),
  )
  store.fail(request) |> result.map_error(store_refusal)
}

fn store_refusal(error: StoreError) -> Refusal {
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
