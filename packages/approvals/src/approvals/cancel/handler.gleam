//// Slice: the turn that asked takes its question back.

import approvals/domain
import approvals/ports
import gleam/result

/// `turn_id` is the turn that asked. No other one may take the question back.
pub type Command {
  Command(request_id: String, turn_id: String)
}

/// A repeat is no error. A yes that was already used cannot be taken back.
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
