//// Slice: give a person a role in a scope, change it or take it away.

import gleam/bool
import gleam/option.{type Option}
import gleam/result
import rights/domain
import rights/ports

pub type Command {
  Command(
    scope: String,
    member: String,
    role: Option(domain.Role),
    seen: Int,
    person: String,
  )
}

pub fn handle(
  store: ports.Store,
  command: Command,
) -> Result(domain.Outcome, ports.StoreError) {
  use new <- result.try(checked(command) |> result.map_error(ports.Refused))
  store.change_role(new)
}

fn checked(command: Command) -> Result(ports.NewRole, domain.Refusal) {
  let Command(scope:, member:, role:, seen:, person:) = command
  use _ <- result.try(domain.check_person(person, "person"))
  use _ <- result.try(domain.check_person(member, "member"))
  use <- bool.guard(
    when: seen < 0,
    return: Error(domain.Invalid(field: "seen")),
  )
  use scope <- result.try(domain.scope_from_text(scope))
  use _ <- result.map(domain.check_role(scope, role))
  ports.NewRole(scope:, member:, role:, seen:, person:)
}
