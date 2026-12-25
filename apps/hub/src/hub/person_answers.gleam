//// How the hub reads what `rights` and `people` answer about a person and their
//// sessions.

import gleam/option.{type Option, None}
import gleam/result
import gleam/string
import hub/reply
import people
import rights
import sessions
import wisp.{type Response}

/// The owner of a session. One from before the people belongs to the local user.
pub fn or_local(
  found: Result(String, rights.Refusal),
) -> Result(String, rights.Refusal) {
  case found {
    Ok(owner) -> Ok(owner)
    Error(refusal) ->
      case refusal {
        rights.NotFound -> Ok(people.local_user.id)
        rights.Invalid(_)
        | rights.Denied
        | rights.TeamExists
        | rights.RoleChanged
        | rights.LastAdministrator
        | rights.AdministratorExists
        | rights.TryAgain
        | rights.Failed(_) -> Error(refusal)
      }
  }
}

/// The scope of the team of a session. One without a row is personal.
pub fn or_personal(
  found: Result(Option(String), rights.Refusal),
) -> Result(Option(String), rights.Refusal) {
  case found {
    Ok(team) -> Ok(team)
    Error(refusal) ->
      case refusal {
        rights.NotFound -> Ok(None)
        rights.Invalid(_)
        | rights.Denied
        | rights.TeamExists
        | rights.RoleChanged
        | rights.LastAdministrator
        | rights.AdministratorExists
        | rights.TryAgain
        | rights.Failed(_) -> Error(refusal)
      }
  }
}

/// What the person sees when a conversation is refused.
pub fn refused(refusal: rights.Refusal) -> Response {
  case refusal {
    rights.NotFound -> reply.refuse(sessions.UnknownSession)
    rights.Invalid(_) -> reply.refuse(sessions.InvalidSessionId)
    rights.TryAgain -> reply.problem("try_again", 503)
    rights.Denied
    | rights.TeamExists
    | rights.RoleChanged
    | rights.LastAdministrator
    | rights.AdministratorExists
    | rights.Failed(_) -> reply.defect("rights: " <> string.inspect(refusal))
  }
}

pub fn is_administrator(
  store: rights.Store,
  person_id: String,
) -> Result(Bool, rights.Refusal) {
  case rights.require_administrator(store, person: person_id) {
    Ok(Nil) -> Ok(True)
    Error(refusal) ->
      case refusal {
        rights.Denied -> Ok(False)
        rights.Invalid(_)
        | rights.NotFound
        | rights.TeamExists
        | rights.RoleChanged
        | rights.LastAdministrator
        | rights.AdministratorExists
        | rights.TryAgain
        | rights.Failed(_) -> Error(refusal)
      }
  }
}

/// A database that is away is no defect.
pub fn log_rights(refusal: rights.Refusal) -> Nil {
  case refusal {
    rights.TryAgain -> Nil
    rights.Invalid(_)
    | rights.NotFound
    | rights.Denied
    | rights.TeamExists
    | rights.RoleChanged
    | rights.LastAdministrator
    | rights.AdministratorExists
    | rights.Failed(_) -> wisp.log_error("rights: " <> string.inspect(refusal))
  }
}

/// Passes the answer on. Every refusal but `TryAgain` also goes to the log.
pub fn logged_rights(
  found: Result(a, rights.Refusal),
) -> Result(a, rights.Refusal) {
  use refusal <- result.map_error(found)
  log_rights(refusal)
  refusal
}

/// Passes the answer on. Every refusal but `TryAgain` also goes to the log.
pub fn logged_people(
  found: Result(a, people.Refusal),
) -> Result(a, people.Refusal) {
  use refusal <- result.map_error(found)
  log_people(refusal)
  refusal
}

fn log_people(refusal: people.Refusal) -> Nil {
  case refusal {
    // A database that is away does not say that the person left.
    people.TryAgain(..) -> Nil
    people.NotSignedIn
    | people.AttemptRefused
    | people.ProviderRefused(_)
    | people.PersonDisabled
    | people.AwaitingApproval
    | people.UnknownPerson
    | people.LocalUser
    | people.Failed(_) -> wisp.log_error("people: " <> string.inspect(refusal))
  }
}
