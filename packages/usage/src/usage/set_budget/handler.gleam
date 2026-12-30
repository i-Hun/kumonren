//// Slice: set the limit of one budget.

import gleam/result
import pog.{type Connection} as _
import usage/domain
import usage/set_budget/postgres
import usage/store

/// The new limit of an account in a period.
pub type Command {
  Command(account: String, period: String, limit_micro: Int)
}

/// The limit may be below what is spent: the next reservation is then refused.
pub fn handle(
  database: Connection,
  command: Command,
) -> Result(Nil, store.StoreError) {
  use _ <- result.try(
    domain.check_identifier(command.account, "account")
    |> result.map_error(store.Refused),
  )
  use _ <- result.try(
    domain.check_identifier(command.period, "period")
    |> result.map_error(store.Refused),
  )
  use _ <- result.try(
    domain.check_limit(command.limit_micro)
    |> result.map_error(store.Refused),
  )
  postgres.set_budget(
    database,
    command.account,
    command.period,
    command.limit_micro,
  )
}
