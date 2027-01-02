//// Text-model settings are scoped like board choices. A purpose is assigned by
//// the hub at the point of work, never by a prompt, role or engine field.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/claimed_meter
import hub/reply
import identity
import pog
import rights
import sessions
import storage
import task_models
import tasks
import turn_sessions
import usage_requests
import wisp.{type Response}

pub fn review(
  db: pog.Connection,
  board: String,
  session: String,
  inherited: String,
) -> Result(Choice, sessions.Refusal) {
  pin(db, board, "review", session, inherited, "card")
}

pub const advisor = "advisor"

pub const kinds = [
  "chat", "card", "subagent", "specialist", advisor, "review", "judge",
  "scheduled", "compaction", "extraction",
]

pub type Choice {
  Choice(model: String, source: String)
}

pub fn board(
  db: pog.Connection,
  session: String,
) -> Result(String, sessions.Refusal) {
  case claimed_meter.session_right(rights.in_transaction(db), session) {
    Ok(rights.SessionRight(team: Some(team), scopes:, ..)) ->
      case list.contains(scopes, team) {
        True -> Ok(team)
        False -> Error(sessions.UnknownSession)
      }
    Ok(rights.SessionRight(person:, team: None, ..)) -> Ok("person/" <> person)
    Error(rights.TryAgain) -> Error(sessions.TryAgain)
    Error(rights.Failed(detail)) -> Error(sessions.StoreDefect(detail))
    Error(rights.NotFound)
    | Error(rights.Invalid(_))
    | Error(rights.Denied)
    | Error(rights.TeamExists)
    | Error(rights.RoleChanged)
    | Error(rights.LastAdministrator)
    | Error(rights.AdministratorExists) -> Error(sessions.UnknownSession)
  }
}

/// A defect of the store stays one, so that it is logged and not repeated.
pub fn refused(reason: tasks.Refusal) -> sessions.Refusal {
  case reason {
    tasks.TryAgain -> sessions.TryAgain
    tasks.Failed(detail) -> sessions.StoreDefect(detail)
    tasks.Invalid(_)
    | tasks.UnknownTask
    | tasks.IdReused
    | tasks.NotAllowed
    | tasks.Cycle
    | tasks.StaleClaim
    | tasks.ClaimKeyReused -> sessions.StoreDefect("unresolved purpose model")
  }
}

/// The same precedence is used for the settings preview and execution.
/// Only a checked specialist address may reach the specialist branch.
pub fn configured(
  settings: List(#(String, String)),
  kind: String,
) -> Option(Choice) {
  case list.key_find(settings, kind) {
    Ok(name) -> Some(Choice(name, kind))
    Error(_) if kind == "specialist" -> configured(settings, "subagent")
    Error(_) -> None
  }
}

/// Without a saved choice the first model serves: the one of the configuration,
/// unless that is the stand-in of an installation without a model.
/// Never filter a configured name through the catalogue before deciding.
pub fn chat_default(
  settings: List(#(String, String)),
  available: List(String),
) -> Option(Choice) {
  case configured(settings, "chat") {
    Some(choice) -> Some(choice)
    None ->
      case list.filter(available, fn(name) { name != "connect-a-model" }) {
        [first, ..] -> Some(Choice(first, "operator"))
        [] ->
          list.first(available)
          |> option.from_result
          |> option.map(Choice(_, "operator"))
      }
  }
}

pub fn chat(
  db: pog.Connection,
  scope: String,
  requested: Option(String),
  available: List(String),
) -> Result(Choice, sessions.Refusal) {
  case requested {
    Some(name) -> Ok(Choice(name, "explicit"))
    None -> {
      use settings <- result.try(
        task_models.purposes(db, scope) |> result.map_error(refused),
      )
      chat_default(settings, available)
      |> option.to_result(sessions.ModelNotSelected)
    }
  }
}

/// The session stores the selected name. Save its origin in the same
/// transaction so a later change of settings cannot rewrite the receipt.
pub fn open_chat(
  db: pog.Connection,
  session: String,
  requested: Option(String),
  available: List(String),
) -> Result(Option(String), sessions.Refusal) {
  use scope <- result.try(board(db, session))
  use choice <- result.try(chat(db, scope, requested, available))
  use _ <- result.map(
    task_models.pin(db, scope, "chat", session, choice.model, choice.source)
    |> result.map_error(refused),
  )
  Some(choice.model)
}

/// The caller must still resolve the name against the original live catalogue.
pub fn pin(
  db: pog.Connection,
  scope: String,
  kind: String,
  key: String,
  inherited: String,
  source: String,
) -> Result(Choice, sessions.Refusal) {
  use previous <- result.try(
    task_models.pinned(db, scope, kind, key) |> result.map_error(refused),
  )
  case previous {
    Some(#(model, source)) -> Ok(Choice(model, source))
    None -> {
      use settings <- result.try(
        task_models.purposes(db, scope) |> result.map_error(refused),
      )
      let choice =
        option.unwrap(configured(settings, kind), Choice(inherited, source))
      use #(name, origin) <- result.map(
        task_models.pin(db, scope, kind, key, choice.model, choice.source)
        |> result.map_error(refused),
      )
      Choice(name, origin)
    }
  }
}

pub fn scheduled(
  db: pog.Connection,
  session: String,
  operator: String,
) -> Result(String, sessions.Refusal) {
  use scope <- result.try(board(db, session))
  use choice <- result.map(pin(
    db,
    scope,
    "scheduled",
    session,
    operator,
    "operator",
  ))
  choice.model
}

pub fn record(
  db: pog.Connection,
  scope: String,
  kind: String,
  request_id: String,
  choice: Choice,
) -> Result(Nil, sessions.Refusal) {
  usage_requests.record(
    db,
    scope,
    kind,
    request_id,
    choice.source,
    choice.model,
  )
  |> result.map_error(failure)
}

pub fn failure(reason: storage.Failure) -> sessions.Refusal {
  case reason {
    storage.Unavailable -> sessions.TryAgain
    storage.Constraint(detail) | storage.Defect(detail) ->
      sessions.StoreDefect(detail)
  }
}

/// A later message in an executor or review conversation is just chat.
/// An automated correction cannot change the purpose of a running turn.
fn opening(
  db: pog.Connection,
  scope: String,
  grant: identity.Grant,
) -> Result(#(String, String), sessions.Refusal) {
  use binding <- result.try(
    task_models.binding(db, grant.turn_id) |> result.map_error(refused),
  )
  case binding {
    Some(#(_, kind, source)) -> Ok(#(kind, source))
    None -> {
      use runs <- result.try(
        turn_sessions.automated(db, [grant.session_id])
        |> result.map_error(failure),
      )
      let scheduled =
        list.any(runs, fn(run) {
          run.3 == grant.turn_id && string.starts_with(run.2, "trigger-")
        })
      let kind = case scheduled {
        True -> "scheduled"
        False -> "chat"
      }
      use stored <- result.map(
        task_models.pinned(db, scope, kind, grant.session_id)
        |> result.map_error(refused),
      )
      case stored {
        Some(#(name, source)) if name == grant.model -> #(kind, source)
        _ -> #(kind, "session")
      }
    }
  }
}

pub fn ordinary(
  db: pog.Connection,
  grant: identity.Grant,
  id: String,
  next: fn(String, String, String) -> Response,
) -> Response {
  let logged = {
    use scope <- result.try(board(db, grant.session_id))
    use #(kind, source) <- result.try(opening(db, scope, grant))
    use _ <- result.map(record(db, scope, kind, id, Choice(grant.model, source)))
    #(scope, kind, source)
  }
  case logged {
    Ok(#(scope, kind, source)) -> next(scope, kind, source)
    Error(reason) -> reply.refuse(reason)
  }
}
