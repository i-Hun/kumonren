//// Lets a paused trigger go on.

import gleam/bool
import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import storage
import triggers/domain
import triggers/manage/postgres as manage
import triggers/manage/sql
import triggers/starts

/// Why a trigger did not go on.
pub type NotResumed {
  Unknown
  DefinitionChanged
  /// The expression or the zone gives no time any more.
  NothingToStart
  NotWritten(storage.Failure)
}

/// Goes on from the first time after `now`. A single time that passed while it
/// was paused starts now. The trigger stays locked until the caller commits.
pub fn handle(
  transaction: pog.Connection,
  calendar: starts.Calendar(storage.Failure),
  person_id: String,
  id: String,
  definition_version: Option(Int),
  now now: Int,
) -> Result(Nil, NotResumed) {
  use <- bool.guard(id == "", Error(Unknown))
  use found <- result.try(
    sql.resume_plan(transaction, id, person_id)
    |> result.map_error(fn(error) { NotWritten(storage.failure(error)) }),
  )
  case found.rows {
    [] -> Error(Unknown)
    [row, ..] -> {
      let current = case row.definition_version {
        0 -> None
        version -> Some(version)
      }
      use <- bool.guard(definition_version != current, Error(DefinitionChanged))
      use <- bool.guard(!row.paused, Ok(Nil))
      use start <- result.try(case row.event, row.cron, row.next_at {
        True, _, _ -> Ok(None)
        // A single time that has run has nothing to go on with.
        False, "", 0 -> Ok(None)
        False, "", at -> {
          let at = int.max(at, now)
          Ok(Some(domain.Start(at:, slot: at)))
        }
        False, expression, _ ->
          starts.following(calendar, expression, row.zone, now)
          |> result.map(Some)
          |> result.map_error(fn(unplanned) {
            case unplanned {
              starts.ClockFailed(failure) -> NotWritten(failure)
              starts.Refused(_) -> NothingToStart
            }
          })
      })
      manage.resume(transaction, person_id, id, start)
      |> result.replace(Nil)
      |> result.map_error(NotWritten)
    }
  }
}
