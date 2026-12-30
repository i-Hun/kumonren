//// Slice: the first administrator, appointed by the installation itself.

import gleam/result
import rights/domain
import rights/first_administrator/postgres
import rights/ports
import rights/store

/// Refused when somebody else is an administrator already. It checks no right.
pub fn handle(
  store: store.Store,
  person: String,
) -> Result(domain.Outcome, ports.StoreError) {
  use _ <- result.try(
    domain.check_person(person, "person") |> result.map_error(ports.Refused),
  )
  case store {
    store.Pool(database) -> postgres.appoint(database, person)
    store.Within(transaction) -> postgres.appoint_in(transaction, person)
  }
}
