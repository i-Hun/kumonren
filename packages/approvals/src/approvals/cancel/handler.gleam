//// Slice: the turn that asked takes its question back.

import approvals/domain
import approvals/ports
import gleam/result

pub type Command {
  Command(request_id: String, turn_id: String)
}

pub fn handle(
  store: ports.Store,
  command: Command,
) -> Result(domain.Step, ports.StoreError) {
  use _ <- result.try(checked(command) |> result.map_error(ports.Refused))
  store.cancel(command.request_id, command.turn_id)
}

fn checked(command: Command) -> Result(Nil, domain.Refusal) {
  use _ <- result.try(domain.check_identifier(command.request_id, "request_id"))
  domain.check_identifier(command.turn_id, "turn_id")
}
