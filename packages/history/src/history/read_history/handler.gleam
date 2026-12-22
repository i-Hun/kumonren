//// Slice: read the full history of a turn. No checkpoint changes it.

import gleam/result
import history/domain
import history/ports.{type HistoryStore}

pub type Refusal {
  Rejected(domain.Invalid)
  TryAgain
  Failed(detail: String)
}

pub fn handle(
  store: HistoryStore,
  turn_id turn_id: String,
) -> Result(List(domain.Recorded), Refusal) {
  use _ <- result.try(
    domain.check_turn_id(turn_id) |> result.map_error(Rejected),
  )
  store.read(turn_id) |> result.map_error(store_refusal)
}

fn store_refusal(error: ports.StoreError) -> Refusal {
  case error {
    ports.StoreUnavailable -> TryAgain
    ports.StoreDefect(detail:) -> Failed(detail)
    ports.StoreRefused(_) -> Failed("a read was refused")
  }
}
