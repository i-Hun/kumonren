//// Slice: every change of the roles in a scope, for those who may change them and
//// for an auditor.

import gleam/result
import rights/domain
import rights/ports

/// `person` is who asks, not whose roles they are.
pub type Command {
  Command(scope: String, person: String)
}

/// A person who may not see the roles learns no more than from a change.
pub fn handle(
  store: ports.Store,
  command: Command,
) -> Result(List(ports.RoleChange), ports.StoreError) {
  let Command(scope:, person:) = command
  use scope <- result.try(
    domain.check_person(person, "person")
    |> result.try(fn(_) { domain.scope_from_text(scope) })
    |> result.map_error(ports.Refused),
  )
  use presence <- result.try(store.find_scope(scope))
  use held <- result.try(store.held(person))
  use _ <- result.try(
    domain.sees_roles(held, scope, presence:) |> result.map_error(ports.Refused),
  )
  store.list_roles(scope)
}
