//// Slice: the hub ends one turn whose engine must stop but is silent.

import gleam/option.{type Option}
import gleam/result
import sessions/adapters.{type TurnStore}
import sessions/close_stopped/postgres
import sessions/ports.{type StoreError}
import sessions/refusal.{type Refusal}

/// The id of the ended turn, or nothing if there is none.
pub fn handle(store: TurnStore) -> Result(Option(String), Refusal) {
  postgres.close(store.database, store.tell) |> result.map_error(store_refusal)
}

pub fn store_refusal(error: StoreError) -> Refusal {
  case error {
    ports.StoreUnavailable -> refusal.TryAgain
    ports.StoreDefect(detail:) -> refusal.StoreDefect(detail)
    ports.StoreRefused(_) -> refusal.StoreDefect("unexpected refusal")
  }
}
