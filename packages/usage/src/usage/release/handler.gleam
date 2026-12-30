//// Slice: release a reservation that was not sent.

import gleam/result
import pog.{type Connection} as _
import usage/domain
import usage/release/postgres
import usage/store

/// The request that will not be sent.
pub type Command {
  Command(request_id: String)
}

/// A repeat is no error. A sent request is refused.
pub fn handle(
  database: Connection,
  command: Command,
) -> Result(domain.Step, store.StoreError) {
  use _ <- result.try(
    domain.check_id(command.request_id)
    |> result.map_error(store.Refused),
  )
  postgres.release(database, command.request_id)
}
