//// Erasure in the public API: the person deletes the content of one
//// of their conversations, an administrator that of a person.

import audit
import gleam/json
import gleam/option
import gleam/string
import hub/context.{type Context}
import hub/erase
import hub/record
import hub/reply
import people.{type Person}
import rights
import storage
import wisp.{type Request, type Response}

/// The route has checked that the session is the person's own.
pub fn conversation(
  context: Context,
  person: Person,
  session_id: String,
) -> Response {
  let by = audit.Person(person.id)
  case erase.conversation(context.database, context.turns, session_id, by:) {
    Ok(Nil) -> wisp.no_content()
    Error(failure) -> refuse(failure)
  }
}

/// `{"conversations": N}` once all of the person is gone.
pub fn person(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [member] -> {
      let store = rights.postgres(context.database)
      case rights.require_administrator(store, person: person.id) {
        Ok(Nil) -> {
          let by = audit.Person(person.id)
          case erase.person(context.database, context.turns, member, by:) {
            Ok(count) -> reply.ok([#("conversations", json.int(count))], 200)
            Error(failure) -> refuse(failure)
          }
        }
        Error(rights.Denied) -> {
          // The id in the path is the text of the caller and is not kept.
          let by = audit.Person(person.id)
          record.action(
            by,
            option.None,
            "person.erased",
            "person",
            audit.Denied,
          )
          |> record.keep(context, _)
          reply.problem("forbidden", 403)
        }
        Error(rights.TryAgain) -> reply.problem("try_again", 503)
        Error(rights.Invalid(_) as refusal)
        | Error(rights.NotFound as refusal)
        | Error(rights.TeamExists as refusal)
        | Error(rights.RoleChanged as refusal)
        | Error(rights.LastAdministrator as refusal)
        | Error(rights.AdministratorExists as refusal)
        | Error(rights.Failed(_) as refusal) -> {
          wisp.log_error("erasure: " <> string.inspect(refusal))
          wisp.internal_server_error()
        }
      }
    }
    _ -> wisp.not_found()
  }
}

fn refuse(failure: erase.Failure) -> Response {
  case failure {
    erase.Busy -> reply.problem("turns_running", 409)
    erase.UnknownPerson -> reply.problem("unknown_person", 404)
    erase.NotStored(storage.Unavailable) -> reply.problem("try_again", 503)
    erase.NotStored(storage.Constraint(_))
    | erase.NotStored(storage.Defect(_))
    | erase.Refused(_) -> {
      wisp.log_error("erasure: " <> erase.failure_to_string(failure))
      wisp.internal_server_error()
    }
  }
}
