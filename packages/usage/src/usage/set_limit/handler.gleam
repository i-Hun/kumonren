//// Slice: set the limit of a person or a team, or remove it.

import gleam/option.{type Option, None, Some}
import gleam/result
import usage/domain
import usage/ports

/// `limit_micro` is `None` to remove the limit.
pub type Command {
  Command(account: String, period: String, limit_micro: Option(Int))
}

/// Removing a limit that is not there is no error.
pub fn handle(
  store: ports.Store,
  command: Command,
) -> Result(Nil, ports.StoreError) {
  use _ <- result.try(checked(command) |> result.map_error(ports.Refused))
  store.set_limit(command.account, command.period, command.limit_micro)
}

fn checked(command: Command) -> Result(Nil, domain.Refusal) {
  use _ <- result.try(domain.check_identifier(command.account, "account"))
  use _ <- result.try(domain.check_identifier(command.period, "period"))
  case command.limit_micro {
    Some(limit) -> domain.check_limit(limit)
    None -> Ok(Nil)
  }
}
