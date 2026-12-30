//// Slice: an administrator takes every role of a person away.

import gleam/result
import rights/domain
import rights/ports
import rights/shut_out/postgres
import rights/store

pub type Command {
  Command(member: String, by: String)
}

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
    store.Pool(database) -> postgres.shut_out(database, member, by)
    store.Within(transaction) -> postgres.shut_out_in(transaction, member, by)
  }
}
