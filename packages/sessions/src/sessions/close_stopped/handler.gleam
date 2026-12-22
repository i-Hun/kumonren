//// Slice: the hub ends one turn whose engine must stop but is silent.

import gleam/option.{type Option}
import gleam/result
import sessions/ports.{type StoreError, type TurnStore}

pub type Refusal {
  TryAgain
  StoreDefect(detail: String)
}

/// The id of the ended turn, or nothing if there is none.
pub fn handle(store: TurnStore) -> Result(Option(String), Refusal) {
  store.close_stopped() |> result.map_error(store_refusal)
}

fn store_refusal(error: StoreError) -> Refusal {
  case error {
    ports.StoreUnavailable -> TryAgain
    ports.StoreDefect(detail:) -> StoreDefect(detail)
    ports.StoreRefused(_) -> StoreDefect("unexpected refusal")
  }
}
