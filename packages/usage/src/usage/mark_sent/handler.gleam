//// Slice: mark one reservation as sent. This is the permission to send, and it
//// succeeds exactly once.

import gleam/result
import usage/domain
import usage/ports

pub type Command {
  Command(request_id: String)
}

pub fn handle(
  store: ports.Store,
  command: Command,
) -> Result(Nil, ports.StoreError) {
  use _ <- result.try(
    domain.check_id(command.request_id)
    |> result.map_error(ports.Refused),
  )
  store.mark_sent(command.request_id)
}
