//// Slice: ask people for the permission to run one action.

import approvals/domain
import approvals/ports
import gleam/result

/// The question as it came. `handle` checks it when there is somebody to ask.
pub type Command {
  Command(
    mode: domain.Mode,
    request_id: String,
    turn_id: String,
    tool: String,
    arguments: String,
    approvers: List(String),
    ttl_seconds: Int,
  )
}

/// Only `AlwaysAsk` stores something, so only then the input is checked.
pub fn handle(
  store: ports.Store,
  command: Command,
) -> Result(domain.Permission, ports.StoreError) {
  case command.mode {
    domain.AlwaysAllow -> Ok(domain.Allowed)
    domain.AlwaysDeny -> Error(ports.Refused(domain.DeniedByMode))
    domain.AlwaysAsk -> ask(store, command)
  }
}

fn ask(
  store: ports.Store,
  command: Command,
) -> Result(domain.Permission, ports.StoreError) {
  use request <- result.try(checked(command) |> result.map_error(ports.Refused))
  use _ <- result.map(store.request(request))
  domain.Waiting(action_digest: domain.digest(domain.requested_action(request)))
}

fn checked(command: Command) -> Result(domain.Request, domain.Refusal) {
  use action <- result.try(domain.action(
    turn_id: command.turn_id,
    tool: command.tool,
    arguments: command.arguments,
  ))
  domain.request(
    request_id: command.request_id,
    action:,
    approvers: command.approvers,
    ttl_seconds: command.ttl_seconds,
  )
}
