//// When a trigger starts next. Pure.
////
//// A wall time is what a clock of a zone shows, written as seconds since 1970 of
//// that clock. An instant is seconds since 1970 in UTC.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import triggers/domain.{
  type Invalid, type Plan, type Start, Cron, Event, Once, Start,
}

/// Times that the clock of a zone skips. A change of the clock hides at most a
/// day of minutes.
const skipped_limit = 1500

/// The expression gives no next time, or cannot be read.
pub type NoMatch {
  NoMatch
}

/// The clocks and the cron expressions. `Error` of `wall` and `instant` is a
/// failure of the store that knows the zones.
pub type Calendar(failure) {
  Calendar(
    /// The first wall time after this one that the expression matches.
    next: fn(String, Int) -> Result(Int, NoMatch),
    /// What the clock of the zone shows at an instant.
    wall: fn(Int, String) -> Result(Int, failure),
    /// When the clock of the zone shows this wall time, the last time if it
    /// comes twice.
    instant: fn(Int, String) -> Result(Int, failure),
    known: fn(String) -> Result(Bool, failure),
  )
}

pub type Unplanned(failure) {
  Refused(Invalid)
  ClockFailed(failure)
}

/// The first start after `after`, none for a trigger that waits for events. A
/// single time starts only if it is still to come.
pub fn first(
  calendar: Calendar(failure),
  plan: Plan,
  after after: Int,
) -> Result(Option(Start), Unplanned(failure)) {
  case plan {
    Event(..) -> Ok(None)
    Once(at:) ->
      case at > after {
        True -> Ok(Some(Start(at:, slot: at)))
        False -> Error(Refused(domain.NeverStarts))
      }
    Cron(expression:, zone:) -> {
      use known <- result.try(
        calendar.known(zone) |> result.map_error(ClockFailed),
      )
      use <- bool.guard(!known, Error(Refused(domain.UnknownZone)))
      following(calendar, expression, zone, after) |> result.map(Some)
    }
  }
}

/// The first wall time of the expression whose instant is after `after`. A time
/// that the clock of the zone skips starts when the clock has jumped over it. A
/// time that comes twice starts once, unless the expression goes through the
/// hours: "every 15 minutes" has no pause when the clock is set back.
pub fn following(
  calendar: Calendar(failure),
  expression: String,
  zone: String,
  after: Int,
) -> Result(Start, Unplanned(failure)) {
  use wall <- result.try(
    calendar.wall(after, zone) |> result.map_error(ClockFailed),
  )
  use #(at, planned) <- result.try(seek(
    calendar,
    expression,
    zone,
    after,
    wall,
    skipped_limit,
  ))
  use <- bool.guard(
    !through_the_hours(expression),
    Ok(Start(at:, slot: planned)),
  )
  // By so much the clock is set back between `after` and the start.
  let back = at - after - { planned - wall }
  use at <- result.map(case back > 0 {
    True -> set_back(calendar, expression, zone, at, planned, wall, back)
    False -> Ok(at)
  })
  // The wall time may be that of two starts, the instant is not. Times of an
  // expression have whole minutes: the second keeps it apart from a wall time.
  Start(at:, slot: at + 1)
}

/// Whether the field of the hour is an interval.
fn through_the_hours(expression: String) -> Bool {
  let fields =
    string.replace(string.trim(expression), "\t", " ")
    |> string.split(" ")
    |> list.filter(fn(field) { field != "" })
  case fields {
    ["@hourly"] -> True
    [_, hour, ..] -> string.contains(hour, "*") || string.contains(hour, "/")
    _ -> False
  }
}

fn seek(
  calendar: Calendar(failure),
  expression: String,
  zone: String,
  after: Int,
  from: Int,
  tries: Int,
) -> Result(#(Int, Int), Unplanned(failure)) {
  use wall <- result.try(next(calendar, expression, from))
  use at <- result.try(
    calendar.instant(wall, zone) |> result.map_error(ClockFailed),
  )
  case at > after, tries {
    True, _ -> Ok(#(at, wall))
    False, 0 -> Error(Refused(domain.NeverStarts))
    False, _ -> seek(calendar, expression, zone, after, wall, tries - 1)
  }
}

/// The first instant before `at` at which the clock shows a time of the
/// expression, or `at`. The clock is set back in between: first it may still get
/// to the planned time, then it shows once more what it showed before.
fn set_back(
  calendar: Calendar(failure),
  expression: String,
  zone: String,
  at: Int,
  planned: Int,
  wall: Int,
  back: Int,
) -> Result(Int, Unplanned(failure)) {
  use shown <- result.try(shows(calendar, zone, at - back, planned))
  use <- bool.guard(shown, Ok(at - back))
  again(calendar, expression, zone, at, at - planned, wall - back)
}

fn again(
  calendar: Calendar(failure),
  expression: String,
  zone: String,
  at: Int,
  offset: Int,
  from: Int,
) -> Result(Int, Unplanned(failure)) {
  use wall <- result.try(next(calendar, expression, from))
  let sooner = wall + offset
  use <- bool.guard(sooner >= at, Ok(at))
  use shown <- result.try(shows(calendar, zone, sooner, wall))
  case shown {
    True -> Ok(sooner)
    False -> again(calendar, expression, zone, at, offset, wall)
  }
}

fn next(
  calendar: Calendar(failure),
  expression: String,
  from: Int,
) -> Result(Int, Unplanned(failure)) {
  calendar.next(expression, from)
  |> result.replace_error(Refused(domain.InvalidExpression))
}

fn shows(
  calendar: Calendar(failure),
  zone: String,
  at: Int,
  wall: Int,
) -> Result(Bool, Unplanned(failure)) {
  calendar.wall(at, zone)
  |> result.map(fn(shown) { shown == wall })
  |> result.map_error(ClockFailed)
}

/// Only for a plan that comes again: none after a single time.
pub fn after_run(
  calendar: Calendar(failure),
  plan: Plan,
  now: Int,
) -> Result(Option(Start), Unplanned(failure)) {
  case plan {
    Once(_) | Event(..) -> Ok(None)
    Cron(expression:, zone:) ->
      following(calendar, expression, zone, now) |> result.map(Some)
  }
}
