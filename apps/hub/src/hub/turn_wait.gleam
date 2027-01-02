//// Deadlines of a waiting turn that need no person.

import delegation
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/held_call
import hub/send_record
import mcp_plans
import model_routes
import pog
import sessions
import storage

/// The next look at slow work, then the parts of a split, then the reset of
/// the quotas of all model routes.
pub fn unattended(
  db: pog.Connection,
  turn_id: String,
) -> Result(Option(String), held_call.Failure) {
  use parts <- result.try(
    delegation.open_deadline(db, turn_id)
    |> result.map_error(fn(failure) {
      held_call.Stored(send_record.unavailable(failure))
    }),
  )
  use look <- result.try(
    mcp_plans.next_look(db, turn_id)
    |> result.map_error(fn(_) { held_call.Claim(sessions.TryAgain) }),
  )
  use reset <- result.map(
    model_routes.parked(db, turn_id)
    |> result.map_error(fn(failure) {
      held_call.Stored(send_record.unavailable(failure))
    }),
  )
  look |> option.or(parts) |> option.or(reset)
}

/// What a waiting person is told about time: when the plan looks again, or
/// else when the turn looks for money again or the earliest quota of the models
/// comes back.
pub fn shown(
  db: pog.Connection,
  turn_id: String,
  look: Option(String),
) -> Result(Option(#(String, String)), storage.Failure) {
  case look {
    Some(time) -> Ok(Some(#("looks_again_at", time)))
    None -> {
      use money <- result.try(model_routes.money_wait(db, [turn_id]))
      use reset <- result.map(model_routes.parked(db, turn_id))
      option.map(money, fn(time) { #("limit_looks_again_at", time) })
      |> option.or(option.map(reset, fn(time) { #("models_resume_at", time) }))
    }
  }
}
