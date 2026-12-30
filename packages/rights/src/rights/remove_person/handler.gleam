//// Slice: a person who is shut out loses every role.

import gleam/result
import rights/domain
import rights/ports
import rights/remove_person/postgres
import rights/store

/// `by` is who the record names.
pub type Command {
  Command(member: String, by: String)
}

/// A person without a role is no error. It checks no right.
pub fn handle(
  store: store.Store,
  command: Command,
) -> Result(Nil, ports.StoreError) {
  let Command(member:, by:) = command
  use _ <- result.try(
    domain.check_person(member, "member")
    |> result.try(fn(_) { domain.check_person(by, "by") })
    |> result.map_error(ports.Refused),
  )
  case store {
    store.Pool(database) -> postgres.remove(database, member, by)
    store.Within(transaction) -> postgres.remove_in(transaction, member, by)
  }
}
