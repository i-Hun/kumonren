//// Team roles in the browser. `packages/rights` alone decides who may see and
//// change them: these routes pass the signed-in person on as the actor. Whoever
//// may not manage a team gets the answer of a team that does not exist.
////
//// One local user is the administrator that the hub names at its start: they see
//// every team and may create one, and the only person to add is themself.

import gleam/http.{Get, Post}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/reply
import hub/sign_in
import hub/team_roles
import hub/teams_pages
import people.{type Visit}
import rights
import storage
import wisp.{type Request, type Response}

/// `path` is what follows `/teams`.
pub fn handle(request: Request, ctx: Context, path: List(String)) -> Response {
  use visit <- sign_in.require_visit(request, ctx)
  case path, request.method {
    [], Get -> index(ctx, visit)
    [], Post -> create(request, ctx, visit)
    [name], Get -> team(ctx, visit, name)
    [name], Post -> change(request, ctx, visit, name)
    [], _ | [_], _ -> wisp.method_not_allowed([Get, Post])
    _, _ -> wisp.not_found()
  }
}

fn index(ctx: Context, visit: Visit) -> Response {
  case team_roles.management(ctx, visit.person) {
    Ok(management) -> teams_pages.index(visit, management)
    Error(refusal) -> refuse(refusal)
  }
}

fn create(request: Request, ctx: Context, visit: Visit) -> Response {
  use fields <- sign_in.form(request, ctx, visit.form_key)
  case list.key_find(fields, "team") {
    Error(Nil) -> wisp.bad_request("Missing team")
    Ok(name) ->
      case team_roles.create(ctx, visit.person, name) {
        Ok(Nil) -> wisp.redirect("/teams/" <> name)
        Error(refusal) -> refuse(refusal)
      }
  }
}

fn team(ctx: Context, visit: Visit, name: String) -> Response {
  case team_roles.read(ctx, visit.person, name) {
    Ok(team_roles.Roster(members:, candidates:, history:)) ->
      teams_pages.team(visit, name, members, candidates, history)
    Error(team_roles.Hidden(refusal)) -> refuse(refusal)
    Error(team_roles.Nameless(refusal)) -> refuse_people(refusal)
    Error(team_roles.NotRecorded) -> teams_pages.no_answer()
  }
}

fn change(
  request: Request,
  ctx: Context,
  visit: Visit,
  name: String,
) -> Response {
  use fields <- sign_in.form(request, ctx, visit.form_key)
  case target(fields), role(fields) {
    Ok(#(seen, member)), Ok(role) ->
      case team_roles.change(ctx, visit.person, name, member, role, seen) {
        Ok(Nil) -> wisp.redirect("/teams/" <> name)
        Error(team_roles.Rights(refusal)) -> refuse(refusal)
        Error(team_roles.People(refusal)) -> refuse_people(refusal)
        Error(team_roles.NotActive) -> teams_pages.not_active()
        Error(team_roles.Database(storage.Unavailable)) ->
          teams_pages.no_answer()
        Error(team_roles.Database(storage.Constraint(_) as failure))
        | Error(team_roles.Database(storage.Defect(_) as failure)) ->
          reply.defect("teams: " <> string.inspect(failure))
      }
    _, _ -> wisp.bad_request("Missing or invalid person or role")
  }
}

type FieldError {
  NoField(name: String)
  BadField(name: String, value: String)
}

/// The field `member` is `SEEN:ID`: the number of the last change of this person
/// that the page showed, and who it is.
fn target(
  fields: List(#(String, String)),
) -> Result(#(Int, String), FieldError) {
  let name = "member"
  use value <- result.try(
    list.key_find(fields, name) |> result.replace_error(NoField(name)),
  )
  {
    use #(seen, member) <- result.try(string.split_once(value, ":"))
    use seen <- result.map(int.parse(seen))
    #(seen, member)
  }
  |> result.replace_error(BadField(name:, value:))
}

fn role(
  fields: List(#(String, String)),
) -> Result(Option(rights.Role), FieldError) {
  let name = "role"
  case list.key_find(fields, name) {
    Ok("member") -> Ok(Some(rights.Member))
    Ok("lead") -> Ok(Some(rights.Lead))
    Ok("none") -> Ok(None)
    Ok(value) -> Error(BadField(name:, value:))
    Error(Nil) -> Error(NoField(name))
  }
}

fn refuse(refusal: rights.Refusal) -> Response {
  case refusal {
    rights.NotFound | rights.Denied -> teams_pages.not_found()
    rights.Invalid(field:) -> teams_pages.invalid(field)
    rights.TeamExists -> teams_pages.team_exists()
    rights.RoleChanged -> teams_pages.stale()
    rights.TryAgain -> teams_pages.no_answer()
    rights.LastAdministrator | rights.AdministratorExists ->
      reply.defect("teams: unexpected refusal")
    rights.Failed(detail:) -> reply.defect("rights: " <> detail)
  }
}

fn refuse_people(refusal: people.Refusal) -> Response {
  case refusal {
    people.TryAgain(detail:) -> {
      wisp.log_warning("teams without an answer about people: " <> detail)
      teams_pages.no_answer()
    }
    people.NotSignedIn
    | people.AttemptRefused
    | people.ProviderRefused(_)
    | people.PersonDisabled
    | people.AwaitingApproval
    | people.UnknownPerson
    | people.LocalUser
    | people.Failed(_) -> reply.defect("people: " <> string.inspect(refusal))
  }
}
