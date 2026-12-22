//// Slice: fail a running turn with a code.

import gleam/result
import sessions/domain
import sessions/ports.{type StoreError, type TurnStore}

pub type Command {
  Command(turn_id: String, code: String)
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
) -> Result(domain.Failed, Refusal) {
  use request <- result.try(
    domain.fail(command.turn_id, command.code) |> result.map_error(Rejected),
  )
  store.fail(request) |> result.map_error(store_refusal)
}

fn store_refusal(error: StoreError) -> Refusal {
  case error {
    ports.StoreUnavailable -> TryAgain
    ports.StoreDefect(detail:) -> StoreDefect(detail)
    ports.StoreRefused(domain.TurnFinished) -> TurnFinished
    ports.StoreRefused(domain.UnknownTurn) -> UnknownTurn
    ports.StoreRefused(_) -> StoreDefect("unexpected refusal")
  }
}
