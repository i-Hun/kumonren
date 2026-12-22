//// Slice: add one event to the history of a turn, exactly once.

import gleam/result
import history/domain
import history/ports.{type HistoryStore, type Receipt}

pub type Command {
  Command(turn_id: String, request_key: String, event: domain.Event)
}

pub type Refusal {
  Rejected(domain.Invalid)
  Refused(domain.Refusal)
  TryAgain
  Failed(detail: String)
}

pub fn handle(
  store: HistoryStore,
  command: Command,
) -> Result(Receipt, Refusal) {
  use entry <- result.try(
    domain.entry(
      turn_id: command.turn_id,
      request_key: command.request_key,
      event: command.event,
    )
    |> result.map_error(Rejected),
  )
  use error <- result.map_error(store.record(entry))
  case error {
    ports.StoreRefused(refusal) -> Refused(refusal)
    ports.StoreUnavailable -> TryAgain
    ports.StoreDefect(detail:) -> Failed(detail)
  }
}
