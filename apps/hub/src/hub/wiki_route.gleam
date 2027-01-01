//// Which model reads a person's words for facts of their wiki. It
//// is the person's choice for this purpose, or the operator's model. Nothing
//// else ever stands in for it.

import gleam/option.{None, Some}
import gleam/result
import hub/context.{type Context}
import hub/model_choice
import hub/purpose
import sessions
import storage
import task_models
import tasks
import wiki_collection.{type Job}

/// The purpose under which the settings, the pin and the costs know this call.
pub const kind = "extraction"

pub type Route {
  /// Ask with this context, which holds the route of the model.
  Ask(Context)
  /// The chosen model is not available and nothing was sent: the item waits
  /// until it is, or until the person chooses another.
  Wait
  /// The model that this item was started with is gone. A paid answer of it
  /// cannot be asked for again, and no other model may answer in its place.
  Gone
}

/// The first start of an item fixes its model, as for other purposes, so a
/// retry asks for the same paid answer although the setting has changed.
pub fn choose(context: Context, job: Job) -> Result(Route, storage.Failure) {
  let db = context.database
  let board = "person/" <> job.person
  use started <- result.try(
    task_models.pinned(db, board, kind, job.key) |> result.map_error(tasks_down),
  )
  case started {
    Some(#(model, source)) ->
      recorded(context, board, job, purpose.Choice(model, source), Gone)
    None -> {
      use settings <- result.try(
        task_models.purposes(db, board) |> result.map_error(tasks_down),
      )
      let wanted =
        purpose.configured(settings, kind)
        |> option.unwrap(purpose.Choice(context.model, "operator"))
      case model_choice.scoped(context, wanted.model) {
        None -> Ok(Wait)
        Some(_) -> {
          use #(model, source) <- result.try(
            task_models.pin(
              db,
              board,
              kind,
              job.key,
              wanted.model,
              wanted.source,
            )
            |> result.map_error(tasks_down),
          )
          recorded(context, board, job, purpose.Choice(model, source), Wait)
        }
      }
    }
  }
}

fn recorded(
  context: Context,
  board: String,
  job: Job,
  choice: purpose.Choice,
  unavailable: Route,
) -> Result(Route, storage.Failure) {
  case model_choice.scoped(context, choice.model) {
    None -> Ok(unavailable)
    Some(route) -> {
      use Nil <- result.map(
        purpose.record(context.database, board, kind, job.key, choice)
        |> result.map_error(sessions_down),
      )
      Ask(route)
    }
  }
}

fn tasks_down(reason: tasks.Refusal) -> storage.Failure {
  case reason {
    tasks.TryAgain -> storage.Unavailable
    tasks.Failed(detail) -> storage.Defect(detail)
    tasks.Invalid(_)
    | tasks.UnknownTask
    | tasks.IdReused
    | tasks.NotAllowed
    | tasks.Cycle
    | tasks.StaleClaim
    | tasks.ClaimKeyReused -> storage.Defect("unresolved extraction model")
  }
}

fn sessions_down(reason: sessions.Refusal) -> storage.Failure {
  case reason {
    sessions.TryAgain -> storage.Unavailable
    sessions.StoreDefect(detail) -> storage.Defect(detail)
    sessions.InvalidSessionId
    | sessions.InvalidRequestKey
    | sessions.InvalidTurnId
    | sessions.InvalidClaimKey
    | sessions.InvalidCode
    | sessions.InvalidSandboxName
    | sessions.InvalidClaimNumber
    | sessions.InvalidLease
    | sessions.InvalidSequence
    | sessions.EmptyText
    | sessions.EmptyAnswer
    | sessions.NullCharacter
    | sessions.TextTooLong(..)
    | sessions.RequestKeyReused
    | sessions.ModelNotSelected
    | sessions.OtherModel
    | sessions.OtherAgent
    | sessions.ModelUnavailable
    | sessions.AgentQuarantined
    | sessions.SharedConversation
    | sessions.TurnIdReused
    | sessions.UnknownMessage
    | sessions.UnknownTurn
    | sessions.UnknownSession
    | sessions.NotClaimed
    | sessions.ClaimLost
    | sessions.TurnFinished
    | sessions.TurnStopped
    | sessions.StopNotRequested
    | sessions.ClaimFinished -> storage.Defect("unrecorded extraction model")
  }
}
