//// Slice: complete a claimed turn with an answer.

import gleam/result
import sessions/domain
import sessions/ports.{type StoreError, type TurnStore}

pub type Command {
  Command(
    turn_id: String,
    claim_number: Int,
    answer: String,
    private_draft: String,
  )
}

pub type Refusal {
  Rejected(domain.Invalid)
  NotClaimed
  ClaimLost
  TurnFinished
  TurnStopped
  UnknownTurn
  TryAgain
  StoreDefect(detail: String)
}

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
    |> result.map_error(Rejected),
  )
  store.complete(request) |> result.map_error(store_refusal)
}

fn store_refusal(error: StoreError) -> Refusal {
  case error {
    ports.StoreUnavailable -> TryAgain
    ports.StoreDefect(detail:) -> StoreDefect(detail)
    ports.StoreRefused(domain.NotClaimed) -> NotClaimed
    ports.StoreRefused(domain.ClaimLost) -> ClaimLost
    ports.StoreRefused(domain.TurnFinished) -> TurnFinished
    ports.StoreRefused(domain.TurnStopped) -> TurnStopped
    ports.StoreRefused(domain.UnknownTurn) -> UnknownTurn
    ports.StoreRefused(domain.UnknownMessage)
    | ports.StoreRefused(domain.TurnIdReused)
    | ports.StoreRefused(domain.ClaimFinished)
    | ports.StoreRefused(domain.SandboxBusy)
    | ports.StoreRefused(domain.UnknownSession)
    | ports.StoreRefused(domain.StopNotRequested)
    | ports.StoreRefused(domain.Retry) -> StoreDefect("unexpected refusal")
  }
}
