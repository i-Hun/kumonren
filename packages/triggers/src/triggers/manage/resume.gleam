//// Lets a paused trigger go on.

import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import storage
import triggers/domain
import triggers/manage/postgres as manage
import triggers/manage/sql

/// Why a trigger did not go on.
pub type NotResumed {
  Unknown
  DefinitionChanged
  /// The expression or the zone gives no time any more.
  NothingToStart
  NotWritten(storage.Failure)
}

/// Goes on from the first time after `now`. A single time that passed while it
/// was paused starts now. `tx` is the connection of its transaction.
pub fn handle(
  transaction: pog.Connection,
  calendar: domain.Calendar(storage.Failure),
  person_id: String,
  id: String,
  definition_version: Option(Int),
  now now: Int,
) -> Result(Nil, NotResumed) {
  use found <- result.try(
    sql.resume_plan(transaction, id, person_id)
    |> result.map_error(fn(error) { NotWritten(storage.failure(error)) }),
  )
  let seen = option.unwrap(definition_version, 0)
  case found.rows {
    [] -> Error(Unknown)
    [sql.ResumePlanRow(definition_version: version, ..), ..]
      if version != 0 && version != seen
    -> Error(DefinitionChanged)
    [sql.ResumePlanRow(paused: False, ..), ..] -> Ok(Nil)
    [row, ..] -> {
      use start <- result.try(case row.event, row.cron, row.next_at {
        True, _, _ -> Ok(None)
        // A single time that has run has nothing to go on with.
        False, "", 0 -> Ok(None)
        False, "", at -> {
          let at = int.max(at, now)
          Ok(Some(domain.Start(at:, wall: at)))
        }
        False, expression, _ ->
          domain.following(calendar, expression, row.zone, now)
          |> result.map(Some)
          |> result.map_error(fn(unplanned) {
            case unplanned {
              domain.ClockFailed(failure) -> NotWritten(failure)
              domain.Refused(_) -> NothingToStart
            }
          })
      })
      manage.resume(transaction, person_id, id, start)
      |> result.replace(Nil)
      |> result.map_error(NotWritten)
    }
  }
}
