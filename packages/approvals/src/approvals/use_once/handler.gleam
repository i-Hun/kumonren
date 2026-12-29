//// Slice: use one approval. This is the permission to run the action, and it
//// succeeds exactly once.

import approvals/domain
import approvals/ports
import gleam/result

/// The action that is about to run, not the one that was asked about. The rules
/// compare them.
pub type Command {
  Command(request_id: String, turn_id: String, tool: String, arguments: String)
}

/// Only `Ok(Nil)` permits the action.
pub fn handle(
  store: ports.Store,
  command: Command,
) -> Result(Nil, ports.StoreError) {
  use action <- result.try(checked(command) |> result.map_error(ports.Refused))
  store.use_once(command.request_id, action)
}

fn checked(command: Command) -> Result(domain.Action, domain.Refusal) {
  use _ <- result.try(domain.check_identifier(command.request_id, "request_id"))
  domain.action(
    turn_id: command.turn_id,
    tool: command.tool,
    arguments: command.arguments,
  )
}
