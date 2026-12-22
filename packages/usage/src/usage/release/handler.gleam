//// Slice: release a reservation that was not sent.

import gleam/result
import usage/domain
import usage/ports

pub type Command {
  Command(request_id: String)
}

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
