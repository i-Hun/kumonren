//// Slice: read a session with its messages and turns.

import gleam/result
import sessions/domain
import sessions/ports.{type StoreError, type TurnStore}

pub type Command {
  Command(session_id: String)
}

pub type Refusal {
  Rejected(domain.Invalid)
  UnknownSession
  UnknownTurn
  TryAgain
  StoreDefect(detail: String)
}

pub fn handle(
  store: TurnStore,
  command: Command,
) -> Result(List(domain.Entry), Refusal) {
  use request <- result.try(
    domain.read(command.session_id) |> result.map_error(Rejected),
  )
  store.read(request) |> result.map_error(store_refusal)
}

pub fn turn(
  read: fn(String) -> Result(domain.State, StoreError),
  turn_id: String,
) -> Result(domain.State, Refusal) {
  use id <- result.try(domain.read_turn(turn_id) |> result.map_error(Rejected))
  read(id) |> result.map_error(store_refusal)
}

fn store_refusal(error: StoreError) -> Refusal {
  case error {
    ports.StoreUnavailable -> TryAgain
    ports.StoreDefect(detail:) -> StoreDefect(detail)
    ports.StoreRefused(domain.UnknownSession) -> UnknownSession
    ports.StoreRefused(domain.UnknownTurn) -> UnknownTurn
    ports.StoreRefused(domain.UnknownMessage)
    | ports.StoreRefused(domain.TurnIdReused)
    | ports.StoreRefused(domain.ClaimFinished)
    | ports.StoreRefused(domain.SandboxBusy)
    | ports.StoreRefused(domain.NotClaimed)
    | ports.StoreRefused(domain.ClaimLost)
    | ports.StoreRefused(domain.TurnFinished)
    | ports.StoreRefused(domain.TurnStopped)
    | ports.StoreRefused(domain.StopNotRequested)
    | ports.StoreRefused(domain.Retry) -> StoreDefect("unexpected refusal")
  }
}
