//// Slice: complete a claimed turn with an answer.

import gleam/result
import sessions/domain
import sessions/ports.{type StoreError, type TurnStore}
import sessions/refusal.{type Refusal}

/// The request as it came. `private_draft` may be empty, `answer` may not.
pub type Command {
  Command(
    turn_id: String,
    claim_number: Int,
    answer: String,
    private_draft: String,
  )
}

/// Ends the turn while the claim is live. A repeat with the same texts is no
/// error.
pub fn handle(
  store: TurnStore,
  command: Command,
) -> Result(domain.Completed, Refusal) {
  use request <- result.try(
    domain.complete(
      command.turn_id,
      command.claim_number,
      command.answer,
      command.private_draft,
    )
    |> result.map_error(refusal.Rejected),
  )
  store.complete(request) |> result.map_error(store_refusal)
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
