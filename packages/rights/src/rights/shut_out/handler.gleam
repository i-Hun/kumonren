//// Slice: an administrator takes every role of a person away.

import gleam/result
import rights/domain
import rights/ports

pub type Command {
  Command(member: String, by: String)
}

pub fn handle(
  store: ports.Store,
  command: Command,
) -> Result(Nil, ports.StoreError) {
  let Command(member:, by:) = command
  use _ <- result.try(
    domain.check_person(member, "member")
    |> result.try(fn(_) { domain.check_person(by, "by") })
    |> result.map_error(ports.Refused),
  )
  store.shut_out(member, by)
}
