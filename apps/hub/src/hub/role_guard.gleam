//// Who may open a page of the administration of the chats. A refusal is in the
//// action log, as on the other pages for administrators.

import audit
import gleam/option.{None}
import hub/context.{type Context}
import hub/person_answers
import hub/record
import hub/reply
import people.{type Person}
import rights
import wisp.{type Response}

/// For a change.
pub fn administrator(
  context: Context,
  person: Person,
  action: String,
  target: String,
  next: fn() -> Response,
) -> Response {
  let require = fn(store, person) {
    rights.require_administrator(store, person:)
  }
  permitted(context, person, action, target, require, next)
}

/// For reading: an auditor too.
pub fn reviewer(
  context: Context,
  person: Person,
  action: String,
  target: String,
  next: fn() -> Response,
) -> Response {
  let require = person_answers.require_reviewer
  permitted(context, person, action, target, require, next)
}

fn permitted(
  context: Context,
  person: Person,
  action: String,
  target: String,
  require: fn(rights.Store, String) -> Result(Nil, rights.Refusal),
  next: fn() -> Response,
) -> Response {
  case require(rights.postgres(context.database), person.id) {
    Ok(Nil) -> next()
    Error(rights.TryAgain) | Error(rights.Failed(..)) ->
      reply.problem("try_again", 503)
    Error(rights.NotFound)
    | Error(rights.Denied)
    | Error(rights.Invalid(..))
    | Error(rights.TeamExists)
    | Error(rights.RoleChanged)
    | Error(rights.LastAdministrator)
    | Error(rights.AdministratorExists) -> {
      let by = audit.Person(person.id)
      record.keep(
        context,
        record.action(by, None, action, target, audit.Denied),
      )
      reply.problem("denied", 403)
    }
  }
}
