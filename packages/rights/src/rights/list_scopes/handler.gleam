//// Slice: every scope in which a person may do something.

import gleam/result
import rights/domain
import rights/ports

pub type Command {
  Command(person: String, action: domain.Action)
}

pub fn handle(
  store: ports.Store,
  command: Command,
) -> Result(List(domain.Scope), ports.StoreError) {
  let Command(person:, action:) = command
  use _ <- result.try(
    domain.check_person(person, "person") |> result.map_error(ports.Refused),
  )
  use held <- result.map(store.held(person))
  domain.scopes(person, held, action)
}
