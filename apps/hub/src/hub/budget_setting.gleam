//// The budget of the installation, as the settings name it.

import hub/config.{type Config}
import hub/context
import pog
import usage

/// Writes the configured limit of the budget.
pub fn write(
  database: pog.Connection,
  config: Config,
) -> Result(Nil, usage.Refusal) {
  usage.set_budget(
    usage.postgres(database),
    account: context.account,
    period: context.period,
    limit_micro: config.budget_micro,
  )
}
