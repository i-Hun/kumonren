//// Slice: release a reservation that was not sent.

import gleam/result
import usage/domain
import usage/ports

/// The request that will not be sent.
pub type Command {
  Command(request_id: String)
}

/// A repeat is no error. A sent request is refused.
pub fn handle(
  store: ports.Store,
  command: Command,
) -> Result(domain.Step, ports.StoreError) {
  use _ <- result.try(
    domain.check_id(command.request_id)
    |> result.map_error(ports.Refused),
  )
  store.release(command.request_id)
}
