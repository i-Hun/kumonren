import gleam/option.{None, Some}
import triggers/domain.{Cron, Once, Start}
import triggers/starts.{Calendar}

/// Hourly wall times, on a clock that skips hour 2 and shows hour 3 then.
fn calendar() -> starts.Calendar(Nil) {
  Calendar(
    next: fn(expression, from) {
      case expression {
        "hourly" -> Ok(from / 3600 * 3600 + 3600)
        _ -> Error(starts.NoMatch)
      }
    },
    wall: fn(instant, _) { Ok(instant) },
    instant: fn(wall, _) {
      case wall {
        7200 -> Ok(10_800)
        _ -> Ok(wall)
      }
    },
    known: fn(zone) { Ok(zone == "UTC") },
  )
}

pub fn a_single_time_has_to_be_still_to_come_test() -> Nil {
  assert starts.first(calendar(), Once(100), after: 99)
    == Ok(Some(Start(100, 100)))
  assert starts.first(calendar(), Once(100), after: 100)
    == Error(starts.Refused(domain.NeverStarts))
}

pub fn an_expression_needs_a_known_zone_test() -> Nil {
  assert starts.first(calendar(), Cron("hourly", "Mars/Base"), after: 0)
    == Error(starts.Refused(domain.UnknownZone))
  assert starts.first(calendar(), Cron("never", "UTC"), after: 0)
    == Error(starts.Refused(domain.InvalidExpression))
}

pub fn two_wall_times_at_one_instant_start_once_test() -> Nil {
  // Wall 7200 is skipped and starts at 10800, which is also the next wall time.
  assert starts.following(calendar(), "hourly", "UTC", 3600)
    == Ok(Start(10_800, 7200))
  assert starts.after_run(calendar(), Cron("hourly", "UTC"), 10_800)
    == Ok(Some(Start(14_400, 14_400)))
  assert starts.after_run(calendar(), Once(5), 10) == Ok(None)
}

pub fn a_wall_time_that_is_not_later_is_passed_over_test() -> Nil {
  // The next wall time is at an instant that has passed, as after a clock jumped.
  let jumped =
    Calendar(..calendar(), instant: fn(wall, _) {
      case wall {
        14_400 -> Ok(10_800)
        _ -> Ok(wall)
      }
    })
  assert starts.following(jumped, "hourly", "UTC", 10_800)
    == Ok(Start(18_000, 18_000))
}
