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

fn store_refusal(error: StoreError) -> Refusal {
  case error {
    ports.StoreUnavailable -> TryAgain
    ports.StoreDefect(detail:) -> StoreDefect(detail)
    ports.StoreRefused(domain.UnknownSession) -> UnknownSession
    ports.StoreRefused(_) -> StoreDefect("unexpected refusal")
  }
}
