//// The limit of a day on everything the installation spends.

import gleam/erlang/process
import gleam/option.{None, Some}
import hub/budget_setting
import hub/company_people
import hub/config
import hub/key_support
import hub/support
import limit_windows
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

/// A program is told at once, before its message starts a turn.
pub fn a_spent_day_is_told_to_a_program_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let ann = company_people.someone(database, "Ann")
  let key = key_support.key(context, ann.id)
  let set = fn(micro) {
    usage.set_limit(
      usage.postgres(database),
      account: usage.installation,
      period: limit_windows.day,
      limit_micro: micro,
    )
  }
  // The budget row of the hub, which the key is checked against.
  let assert Ok(Nil) = budget_setting.write(database, support.configuration())
  let assert Ok(Nil) = set(Some(0))
  let answer = key_support.say(context, key, "orders", "r-1")
  let assert Ok(Nil) = set(None)
  assert answer == key_support.problem("limit_reached", 409)
}
