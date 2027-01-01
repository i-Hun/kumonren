//// The limit of a day on everything the installation spends.

import gleam/erlang/process
import gleam/option.{Some}
import hub/budget_setting
import hub/config
import hub/support
import usage

/// The settings with a day limit of `written`.
fn limited(written: String) -> config.Config {
  let settings = support.configuration()
  config.Config(..settings, setting: fn(name) {
    case name {
      "KUMONREN_DAY_BUDGET_MICRO" -> Some(written)
      _ -> settings.setting(name)
    }
  })
}

pub fn a_day_limit_that_is_no_amount_is_refused_test() -> Nil {
  use database <- support.with_database
  assert budget_setting.write(database, limited("twenty"))
    == Error(usage.Invalid("KUMONREN_DAY_BUDGET_MICRO"))
}

pub fn a_spent_day_stops_every_request_test() -> Nil {
  use database <- support.with_database
  let sends = process.new_subject()
  let provider = support.provider(sends, support.model, fn() { Nil })
  let context = support.hub(database, Some(provider))
  let assert Ok(Nil) = budget_setting.write(database, limited("1"))
  let turn = support.claimed(context, support.fresh("s"))
  let answer =
    support.call(
      context,
      turn,
      turn.token,
      "model-calls",
      "m",
      support.model_body(support.model),
    )
  // The limit would stop the other tests of this database.
  let assert Ok(Nil) = budget_setting.write(database, support.configuration())
  assert answer == #(409, "{\"error\":\"budget_exhausted\"}")
  assert support.count(sends) == 0
}
