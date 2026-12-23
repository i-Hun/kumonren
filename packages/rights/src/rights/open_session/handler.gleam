//// Slice: a person starts a conversation, or goes on with one of theirs.

import gleam/result
import rights/domain
import rights/ports

pub type Command {
  Command(person: String, name: String, new_id: String)
}

pub fn handle(
  store: ports.Store,
  command: Command,
) -> Result(String, ports.StoreError) {
  use new <- result.try(checked(command) |> result.map_error(ports.Refused))
  store.open_session(new)
}

fn checked(command: Command) -> Result(ports.NewSession, domain.Refusal) {
  let Command(person:, name:, new_id:) = command
  use _ <- result.try(domain.check_person(person, "person"))
  use _ <- result.try(domain.check_session(name, "name"))
  use _ <- result.map(domain.check_session(new_id, "new_id"))
  ports.NewSession(person:, name:, id: new_id)
}
