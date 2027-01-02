//// Slice: ask people for the permission to run one action.

import approvals/domain
import approvals/ports
import approvals/request/postgres
import approvals/store.{type Store}
import gleam/option.{type Option, None, Some}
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
  store: Store,
  command: Command,
) -> Result(domain.Permission, ports.StoreError) {
  use prepared <- result.try(
    prepare(command) |> result.map_error(ports.Refused),
  )
  case prepared {
    None -> Ok(domain.Allowed)
    Some(request) -> {
      let written = case store {
        store.Requesting(transaction, card) ->
          postgres.within(transaction, request, card)
        store.Pooled(database)
        | store.Deciding(database)
        | store.Reviewing(database, _) -> postgres.request(database, request)
      }
      use _ <- result.map(written)
      domain.Waiting(
        action_digest: domain.digest(domain.requested_action(request)),
      )
    }
  }
}

pub fn prepare(
  command: Command,
) -> Result(Option(domain.Request), domain.Refusal) {
  case command.mode {
    domain.AlwaysAllow -> Ok(None)
    domain.AlwaysDeny -> Error(domain.DeniedByMode)
    domain.AlwaysAsk -> checked(command) |> result.map(Some)
  }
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
