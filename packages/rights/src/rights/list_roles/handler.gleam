//// Slice: every change of the roles in a scope, for those who may change them.

import gleam/result
import pog.{type Connection} as _
import rights/domain
import rights/list_roles/postgres
import rights/ports

/// `person` is who asks, not whose roles they are.
pub type Command {
  Command(scope: String, person: String)
}

/// Only for those who may change the roles there.
pub fn handle(
  database: Connection,
  command: Command,
) -> Result(List(ports.RoleChange), ports.StoreError) {
  let Command(scope:, person:) = command
  use scope <- result.try(
    domain.check_person(person, "person")
    |> result.try(fn(_) { domain.scope_from_text(scope) })
    |> result.map_error(ports.Refused),
  )
  use presence <- result.try(postgres.find_scope(database, scope))
  use held <- result.try(postgres.held(database, person))
  use _ <- result.try(
    domain.manages(held, scope, presence:) |> result.map_error(ports.Refused),
  )
  postgres.list(database, scope)
}
