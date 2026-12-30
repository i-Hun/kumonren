//// Slice: may this person do this in this scope?

import gleam/result
import pog.{type Connection} as _
import rights/check_right/postgres
import rights/domain
import rights/ports

/// The question of one call. Nothing about it is remembered.
pub type Command {
  Command(person: String, action: domain.Action, scope: String)
}

/// Only `Ok(Nil)` is a yes.
pub fn handle(
  database: Connection,
  command: Command,
) -> Result(Nil, ports.StoreError) {
  let Command(person:, action:, scope:) = command
  use scope <- result.try(checked(person, scope))
  use held <- result.try(postgres.held(database, person))
  domain.allows(person, held, scope, action) |> result.map_error(ports.Refused)
}

fn checked(
  person: String,
  scope: String,
) -> Result(domain.Scope, ports.StoreError) {
  domain.check_person(person, "person")
  |> result.try(fn(_) { domain.scope_from_text(scope) })
  |> result.map_error(ports.Refused)
}
