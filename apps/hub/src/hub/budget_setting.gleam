//// The budget of the installation, as the settings name it.

import ffi
import gleam/erlang/process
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

/// The driver waits up to ten seconds before it connects again.
const patience_ms = 30_000

const again_ms = 1000

/// For the hub that was just elected. The election has a connection of its own,
/// so after an outage it may come before the pool has one again.
pub fn write_when_connected(
  database: pog.Connection,
  config: Config,
) -> Result(Nil, usage.Refusal) {
  write_until(database, config, ffi.monotonic_ms() + patience_ms)
}

fn write_until(
  database: pog.Connection,
  config: Config,
  deadline: Int,
) -> Result(Nil, usage.Refusal) {
  let written = write(database, config)
  case written == Error(usage.TryAgain) && ffi.monotonic_ms() < deadline {
    True -> {
      process.sleep(again_ms)
      write_until(database, config, deadline)
    }
    False -> written
  }
}
