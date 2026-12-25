//// Slice: is this person an administrator now?

import gleam/result
import rights/domain
import rights/ports

pub fn handle(
  store: ports.Store,
  person: String,
) -> Result(Nil, ports.StoreError) {
  use _ <- result.try(
    domain.check_person(person, "person") |> result.map_error(ports.Refused),
  )
  use held <- result.try(store.held(person))
  domain.administers(held) |> result.map_error(ports.Refused)
}
