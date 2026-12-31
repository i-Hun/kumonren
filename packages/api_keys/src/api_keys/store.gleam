//// PostgreSQL helper shared by the slices.

import api_keys/domain.{type Owner}
import gleam/result
import pog
import storage

pub type StoreError {
  /// Not stored, or unknown. Safe to send again.
  StoreUnavailable
  /// A defect. Sending again will not help.
  StoreDefect(detail: String)
}

pub fn query(
  result: Result(value, pog.QueryError),
) -> Result(value, StoreError) {
  use error <- result.map_error(result)
  case storage.failure(error) {
    storage.Unavailable -> StoreUnavailable
    storage.Constraint(name:) -> StoreDefect("constraint " <> name)
    storage.Defect(detail:) -> StoreDefect(detail)
  }
}

pub fn owner(text: String) -> Result(Owner, StoreError) {
  domain.owner_from_text(text)
  |> result.replace_error(StoreDefect("an owner of no known kind"))
}
