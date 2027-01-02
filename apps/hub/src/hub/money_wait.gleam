//// What the agent does on a card while a limit on spending is reached: it
//// waits, holds no money, and goes on by itself when there is some again. Only
//// the limits of an account are waited for. That of one turn never frees itself.

import gleam/bool
import gleam/dict
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/reply
import hub/turn_access
import identity
import model_routes
import models
import pog
import sessions
import storage
import task_models
import turn_sessions
import wisp.{type Response}

/// The seconds between two looks for money; the last holds for all later ones.
const pauses = [30, 120, 600, 1800, 3600]

/// Whether money can be back later without a change of this work.
pub fn may_end(refusal: models.Refusal) -> Bool {
  case refusal {
    models.BudgetExhausted
    | models.PersonLimitReached
    | models.TeamLimitReached
    | models.KeyLimitReached -> True
    models.AdmissionDenied(..)
    | models.RouteNotAllowed
    | models.InvalidInput
    | models.ImagesNotAllowed
    | models.UnknownImage
    | models.ImagesUnavailable(..)
    | models.TurnLimitReached
    | models.TurnRequestsExhausted
    | models.RequestIdReused
    | models.AlreadyRequested
    | models.AlreadyReleased
    | models.ContextRefused
    | models.MeterUnavailable
    | models.MeterRefused(..)
    | models.AnswersUnavailable(..)
    | models.OutcomeUnknown(..) -> False
  }
}

/// The answer to a refused request of a turn that now sleeps, none for one that
/// ends. Whoever waits for a chat is told at once, and the lead of a split
/// decides about its parts.
pub fn asleep(
  context: Context,
  grant: identity.Grant,
  payer: String,
  refusal: models.Refusal,
) -> Option(Response) {
  use <- bool.guard(!may_end(refusal) || payer != grant.turn_id, None)
  let sleeps = {
    use works <- result.try(
      task_models.is_agent_work(context.database, grant.turn_id)
      |> result.replace_error(Nil),
    )
    use <- bool.guard(
      !works || !turn_access.still_holds(context, grant),
      Ok(False),
    )
    start(context.database, grant.turn_id)
    |> result.replace(True)
    |> result.replace_error(Nil)
  }
  case sleeps {
    Ok(True) -> Some(reply.problem("models_cooling", 409))
    Ok(False) -> None
    Error(Nil) -> Some(reply.problem("try_again", 503))
  }
}

pub fn start(
  database: pog.Connection,
  turn_id: String,
) -> Result(Nil, storage.Failure) {
  model_routes.park_for_money(database, turn_id, pauses)
}

/// A limit has changed: whoever waits for money looks now. A failure only leaves
/// them to look at the time that they have.
pub fn limit_changed(database: pog.Connection) -> Nil {
  let woken = {
    use turns <- result.try(
      model_routes.end_money_waits(database) |> result.map_error(string.inspect),
    )
    use <- bool.guard(turns == [], Ok(Nil))
    use found <- result.map(
      turn_sessions.read(database, turns) |> result.map_error(string.inspect),
    )
    use #(turn_id, session_id) <- list.each(dict.to_list(found))
    use transaction <- storage.transaction(database, fn(failure) {
      sessions.StoreDefect(string.inspect(failure))
    })
    sessions.wake_turn(transaction, session_id, turn_id)
  }
  case woken {
    Ok(Nil) -> Nil
    Error(failure) ->
      wisp.log_warning("turns without money not woken: " <> failure)
  }
}
