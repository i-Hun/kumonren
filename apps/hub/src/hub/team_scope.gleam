//// Access to an explicitly scoped team reading. A company role is not a
//// substitute for membership of the selected team.

import gleam/json
import hub/context.{type Context}
import hub/reply
import people.{type Person}
import rights
import wisp.{type Response}

pub fn require(
  context: Context,
  person: Person,
  team: String,
  next: fn(String) -> Response,
) -> Response {
  let scope = "team/" <> team
  case
    rights.check(
      rights.postgres(context.database),
      person: person.id,
      action: rights.Use,
      scope:,
    )
  {
    Ok(Nil) -> next(scope)
    Error(refusal) ->
      refuse_with(refusal, fn(_) { reply.problem("unknown_team", 404) })
  }
}

pub fn refuse(refusal: rights.Refusal) -> Response {
  refuse_with(refusal, fn(field) {
    reply.ok(
      [#("error", json.string("invalid")), #("field", json.string(field))],
      422,
    )
  })
}

fn refuse_with(
  refusal: rights.Refusal,
  invalid: fn(String) -> Response,
) -> Response {
  case refusal {
    rights.NotFound | rights.Denied -> reply.problem("unknown_team", 404)
    rights.Invalid(field:) -> invalid(field)
    rights.TryAgain -> reply.problem("try_again", 503)
    rights.Failed(detail:) -> reply.defect(detail)
    rights.TeamExists
    | rights.RoleChanged
    | rights.LastAdministrator
    | rights.AdministratorExists -> reply.defect("unexpected team refusal")
  }
}
