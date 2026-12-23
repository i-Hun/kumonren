//// Slice: the conversation that a person calls by this name.

import gleam/result
import rights/domain
import rights/ports

pub type Command {
  Command(person: String, name: String)
}

pub fn handle(
  store: ports.Store,
  command: Command,
) -> Result(String, ports.StoreError) {
  let Command(person:, name:) = command
  use _ <- result.try(
    domain.check_person(person, "person")
    |> result.try(fn(_) { domain.check_session(name, "name") })
    |> result.map_error(ports.Refused),
  )
  store.find_session(person, name)
}
