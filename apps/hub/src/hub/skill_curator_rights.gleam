//// Who may see and change the curator of one scope, for its API.

import audit
import gleam/option.{None, Some}
import hub/context.{type Context}
import hub/record
import hub/reply
import hub/skill_replies
import people.{type Person}
import rights
import wisp.{type Request, type Response}

pub const installation = "installation"

pub type Access {
  Read
  Manage
}

/// Only `next` for a person who may.
pub fn require(
  context: Context,
  person: Person,
  scope: String,
  access: Access,
  next: fn() -> Response,
) -> Response {
  let checked = case scope, access {
    "installation", Read | "installation", Manage ->
      may(context, person, rights.Publish, "company")
    _, Read -> may(context, person, rights.Write, scope)
    _, Manage -> may(context, person, rights.Publish, scope)
  }
  case checked {
    Ok(Nil) -> next()
    Error(rights.Denied) -> reply.problem("forbidden", 403)
    Error(rights.TryAgain) -> reply.problem("try_again", 503)
    Error(rights.Failed(detail:)) -> reply.defect("skill curator: " <> detail)
    Error(rights.NotFound)
    | Error(rights.Invalid(_))
    | Error(rights.TeamExists)
    | Error(rights.RoleChanged)
    | Error(rights.LastAdministrator)
    | Error(rights.AdministratorExists) -> reply.problem("unknown_scope", 404)
  }
}

pub fn may(
  context: Context,
  person: Person,
  action: rights.Action,
  scope: String,
) -> Result(Nil, rights.Refusal) {
  rights.check(
    rights.postgres(context.database),
    person: person.id,
    action:,
    scope:,
  )
}

pub fn scoped(
  request: Request,
  context: Context,
  person: Person,
  access: Access,
  next: fn(String) -> Response,
) -> Response {
  case skill_replies.query(request, "scope") {
    None -> reply.problem("missing_scope", 422)
    Some(scope) -> require(context, person, scope, access, fn() { next(scope) })
  }
}

pub fn note(
  context: Context,
  person: Person,
  name: String,
  scope: String,
) -> Nil {
  record.keep(
    context,
    record.action(audit.Person(person.id), None, name, scope, audit.Done),
  )
}
