//// Slice: set the limit of one budget.

import gleam/result
import usage/domain
import usage/ports

pub type Command {
  Command(account: String, period: String, limit_micro: Int)
}

pub fn handle(
  store: ports.Store,
  command: Command,
) -> Result(Nil, ports.StoreError) {
  use _ <- result.try(
    domain.check_identifier(command.account, "account")
    |> result.map_error(ports.Refused),
  )
  use _ <- result.try(
    domain.check_identifier(command.period, "period")
    |> result.map_error(ports.Refused),
  )
  use _ <- result.try(
    domain.check_limit(command.limit_micro)
    |> result.map_error(ports.Refused),
  )
  store.set_budget(command.account, command.period, command.limit_micro)
}
