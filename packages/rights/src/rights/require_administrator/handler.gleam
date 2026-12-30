//// Slice: is this person an administrator now?

import gleam/result
import pog.{type Connection} as _
import rights/domain
import rights/ports
import rights/require_administrator/postgres

pub fn handle(
  database: Connection,
  person: String,
) -> Result(Nil, ports.StoreError) {
  use _ <- result.try(
    domain.check_person(person, "person") |> result.map_error(ports.Refused),
  )
  use held <- result.try(postgres.held(database, person))
  domain.administers(held) |> result.map_error(ports.Refused)
}
