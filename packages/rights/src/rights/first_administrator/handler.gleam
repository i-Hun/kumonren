//// Slice: the first administrator, appointed by the installation itself.

import gleam/result
import rights/domain
import rights/ports

/// Refused when somebody else is an administrator already. It checks no right.
pub fn handle(
  store: ports.Store,
  person: String,
) -> Result(domain.Outcome, ports.StoreError) {
  use _ <- result.try(
    domain.check_person(person, "person") |> result.map_error(ports.Refused),
  )
  store.first_administrator(person)
}
