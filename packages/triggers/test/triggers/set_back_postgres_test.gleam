//// The hour that comes twice when a clock is set back, with the zones of
//// PostgreSQL.

import envoy
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import pog
import storage
import triggers

const minute = 60

/// 2026-11-01 00:45 in New York. At 02:00, 75 minutes later, the clock there is
/// set back to 01:00.
const new_york = 1_793_508_300

/// 2026-04-05 02:00 on Lord Howe Island. Its clock is set back by 30 minutes
/// right then.
const lord_howe = 1_775_314_800

/// The minutes after `from` at which the expression starts, up to `until`, as
/// one hub after the other fires them. Each start has a run of its own.
fn starts(
  expression: String,
  zone: String,
  from: Int,
  until: Int,
) -> List(Int) {
  let assert Ok(address) = envoy.get("DATABASE_URL")
  let assert Ok(config) =
    storage.pool(process.new_name("test_pool"), address, 1)
  let assert Ok(started) = pog.start(config)
  let database = started.data
  let person = "p" <> int.to_string(int.random(1_000_000_000))
  let draft =
    triggers.draft(
      None,
      "Check",
      "Check the build",
      None,
      triggers.cron(expression, zone),
      None,
      triggers.kept,
    )
  let assert Ok(id) = triggers.create(database, person, draft, now: from)
  let found = fire(database, person, from, from + until * minute, [])
  let assert Ok(runs) = triggers.history(database, person, id)
  assert list.length(runs) == list.length(found)
  let assert Ok(True) = triggers.remove(database, person, id)
  process.send_exit(started.pid)
  list.map(found, fn(at) { { at - from } / minute })
}

fn fire(
  database: pog.Connection,
  person: String,
  after: Int,
  until: Int,
  found: List(Int),
) -> List(Int) {
  let assert Ok([trigger]) = triggers.of_person(database, person)
  let assert Some(at) = trigger.next_at
  assert at > after
  case at > until {
    True -> list.reverse(found)
    False -> {
      let assert Ok(_) = triggers.fire(database, now: at)
      fire(database, person, at, until, [at, ..found])
    }
  }
}

pub fn a_schedule_through_the_hours_goes_on_in_the_hour_that_comes_again_test() -> Nil {
  let here = starts(_, "America/New_York", new_york, 150)
  assert here("*/15 * * * *") == [15, 30, 45, 60, 75, 90, 105, 120, 135, 150]
  assert here("0 * * * *") == [15, 75, 135]
  assert here("@hourly") == [15, 75, 135]
  assert here("50 */1 * * *") == [5, 65, 125]
  // The clock shows 03:00 once.
  assert starts("0 */3 * * *", "America/New_York", new_york, 400) == [195, 375]
}

pub fn a_time_of_the_day_that_comes_twice_starts_once_test() -> Nil {
  let here = starts(_, "America/New_York", new_york, 1500)
  assert here("30 1 * * *") == [105]
  assert here("0,30 1 * * *") == [75, 105]
}

pub fn a_clock_may_be_set_back_by_half_an_hour_test() -> Nil {
  // From 01:30 on the clock: 01:45, 01:30 again, 01:45, 02:00.
  assert starts(
      "*/15 * * * *",
      "Australia/Lord_Howe",
      lord_howe - 30 * minute,
      60,
    )
    == [15, 30, 45, 60]
}
