//// Slice: open the turn of a message, exactly once.

import gleam/result
import sessions/domain
import sessions/ports.{type StoreError, type TurnStore}

pub type Command {
  Command(turn_id: String, session_id: String, message_sequence: Int)
}

pub type Refusal {
  Rejected(domain.Invalid)
  UnknownMessage
  TurnIdReused
  TryAgain
  StoreDefect(detail: String)
}

pub fn handle(
  store: TurnStore,
  command: Command,
) -> Result(domain.Opened, Refusal) {
  use request <- result.try(
    domain.open(command.turn_id, command.session_id, command.message_sequence)
    |> result.map_error(Rejected),
  )
  store.open(request) |> result.map_error(store_refusal)
}

fn store_refusal(error: StoreError) -> Refusal {
  case error {
    ports.StoreUnavailable -> TryAgain
    ports.StoreDefect(detail:) -> StoreDefect(detail)
    ports.StoreRefused(domain.UnknownMessage) -> UnknownMessage
    ports.StoreRefused(domain.TurnIdReused) -> TurnIdReused
    ports.StoreRefused(domain.ClaimFinished)
    | ports.StoreRefused(domain.SandboxBusy)
    | ports.StoreRefused(domain.UnknownTurn)
    | ports.StoreRefused(domain.UnknownSession)
    | ports.StoreRefused(domain.NotClaimed)
    | ports.StoreRefused(domain.ClaimLost)
    | ports.StoreRefused(domain.TurnFinished)
    | ports.StoreRefused(domain.TurnStopped)
    | ports.StoreRefused(domain.StopNotRequested)
    | ports.StoreRefused(domain.Retry) -> StoreDefect("unexpected refusal")
  }
}
