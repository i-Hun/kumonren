//// The budget of the installation, as the settings name it.

import ffi
import gleam/erlang/process
import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/config.{type Config}
import hub/context
import hub/money_wait
import limit_windows
import pog
import usage

/// What all may spend in a day of UTC; unset or empty sets no such limit.
const day_setting = "KUMONREN_DAY_BUDGET_MICRO"

/// Writes the configured limits of the budget: of all time and of a day.
pub fn write(
  database: pog.Connection,
  config: Config,
) -> Result(Nil, usage.Refusal) {
  let store = usage.postgres(database)
  use day <- result.try(day_limit(config.setting(day_setting)))
  use _ <- result.try(usage.set_budget(
    store,
    account: context.account,
    period: context.period,
    limit_micro: config.budget_micro,
  ))
  use _ <- result.map(usage.set_limit(
    store,
    account: usage.installation,
    period: limit_windows.day,
    limit_micro: day,
  ))
  money_wait.limit_changed(database)
}

/// A value that is no amount stops the start, as one of the budget does.
fn day_limit(written: Option(String)) -> Result(Option(Int), usage.Refusal) {
  case written {
    None | Some("") -> Ok(None)
    Some(text) ->
      case int.parse(text) {
        Ok(micro) if micro > 0 -> Ok(Some(micro))
        Ok(_) | Error(Nil) -> Error(usage.Invalid(day_setting))
      }
  }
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
