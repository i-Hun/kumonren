//// Slice: an administrator, appointed by the installation itself: the first one,
//// or one more in an emergency.

import gleam/result
import rights/domain
import rights/ports

/// `First` is refused when somebody else is an administrator already. It checks
/// no right.
pub fn handle(
  store: ports.Store,
  person: String,
  place: domain.Place,
) -> Result(domain.Outcome, ports.StoreError) {
  use _ <- result.try(
    domain.check_person(person, "person") |> result.map_error(ports.Refused),
  )
  store.first_administrator(person, place)
}
