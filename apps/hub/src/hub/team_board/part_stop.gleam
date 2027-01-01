//// Why the card of a part on a personal board waits for its owner after a stop.

import delegation
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/card_model
import hub/context.{type Context}
import hub/message_intake
import hub/split_guard
import hub/team_board/shared.{type Problem}
import sessions
import tasks

/// While the split goes on, its lead or the owner stopped the part, and the
/// lead may still continue it, also where the call is closed because all of its
/// parts have ended. Else the split took the part with it.
pub fn reason(
  context: Context,
  session_id: String,
) -> Result(#(String, Option(tasks.SystemNotice)), Problem) {
  use split <- result.try(
    delegation.of_part(context.database, session_id)
    |> result.map_error(fn(error) { shared.Turn(message_intake.failed(error)) }),
  )
  use live <- result.map(case split {
    None -> Ok(True)
    Some(split) ->
      split_guard.may_work(context, delegation.Split(..split, closed: False))
      |> result.replace_error(shared.Turn(sessions.TryAgain))
  })
  case live {
    True -> #("The card run was stopped.", Some(tasks.RunStopped))
    False -> card_model.split_over()
  }
}
