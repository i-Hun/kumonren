//// Team roles in the public API. `hub/team_roles` holds what they do; these
//// routes only read the request and write the answer.

import gleam/dynamic/decode
import gleam/json.{type Json}
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/time/calendar
import gleam/time/timestamp
import hub/context.{type Context}
import hub/reply
import hub/team_roles
import people.{type Person}
import rights
import storage
import team_members
import wisp.{type Request, type Response}

/// The teams whose people and roles the caller sees: those that they manage, and
/// each one for an auditor.
pub fn index(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  let seen = {
    use management <- result.try(team_roles.management(context, person))
    use review <- result.map(rights.review(
      rights.postgres(context.database),
      person: person.id,
    ))
    #(management, review.teams)
  }
  case seen {
    Ok(#(rights.Management(team_creation:, ..), teams)) -> {
      let may_create = case team_creation {
        rights.Permitted -> True
        rights.NotPermitted -> False
      }
      reply.ok(
        [
          #("teams", json.array(teams, json.string)),
          #("may_create", json.bool(may_create)),
        ],
        200,
      )
    }
    Error(refusal) -> refuse(refusal)
  }
}

/// A new team under the name in the body.
pub fn create(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use body <- wisp.require_json(request)
  case decode.run(body, decode.at(["team"], decode.string)) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(name) ->
      case team_roles.create(context, person, name) {
        Ok(Nil) -> reply.ok([#("team", json.string(name))], 201)
        Error(refusal) -> refuse(refusal)
      }
  }
}

/// The members of a team, whom it may add, and the changes of its roles.
pub fn members(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [team] ->
      case team_roles.read(context, person, team) {
        Ok(roster) -> show(roster)
        Error(team_roles.Hidden(refusal)) -> refuse(refusal)
        Error(team_roles.Nameless(refusal)) -> refuse_people(refusal)
        Error(team_roles.NotRecorded) -> reply.problem("try_again", 503)
      }
    _ -> wisp.not_found()
  }
}

/// Who is and who was in a team, for its members: whom a card can be given to
/// and what to call those whom the board names.
pub fn colleagues(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [team] ->
      case team_roles.colleagues(context, person, team) {
        Ok(found) -> reply.ok([#("people", json.array(found, colleague))], 200)
        Error(team_roles.Team(team_members.NotFound)) ->
          reply.problem("unknown_team", 404)
        Error(team_roles.Team(team_members.TryAgain)) ->
          reply.problem("try_again", 503)
        Error(team_roles.Team(team_members.Failed(detail:))) ->
          reply.defect("rights: " <> detail)
        Error(team_roles.Names(refusal)) -> refuse_people(refusal)
      }
    _ -> wisp.not_found()
  }
}

fn colleague(colleague: team_roles.Colleague) -> Json {
  json.object([
    #("id", json.string(colleague.id)),
    #("name", json.string(colleague.name)),
    #("current", json.bool(colleague.current)),
  ])
}

fn show(roster: team_roles.Roster) -> Response {
  let member = fn(member: team_roles.Member) {
    json.object([
      #("id", json.string(member.id)),
      #("name", json.string(member.name)),
      #("role", role_json(Some(member.role))),
      #("seen", json.int(member.seen)),
    ])
  }
  let candidate = fn(candidate: team_roles.Candidate) {
    json.object([
      #("id", json.string(candidate.id)),
      #("name", json.string(candidate.name)),
      #("seen", json.int(candidate.seen)),
    ])
  }
  let change = fn(change: team_roles.Change) {
    let at = timestamp.to_rfc3339(change.at, calendar.utc_offset)
    json.object([
      #("at", json.string(at)),
      #("by", json.string(change.by)),
      #("by_person", json.bool(change.by_person)),
      #("member", json.string(change.member)),
      #("role", role_json(change.role)),
    ])
  }
  reply.ok(
    [
      #("may_change", json.bool(roster.may_change)),
      #("members", json.array(roster.members, member)),
      #("candidates", json.array(roster.candidates, candidate)),
      #("history", json.array(roster.history, change)),
    ],
    200,
  )
}

fn role_json(role: Option(rights.Role)) -> Json {
  case role {
    Some(rights.Member) -> json.string("member")
    Some(rights.Lead) -> json.string("lead")
    Some(rights.Auditor) -> json.string("auditor")
    Some(rights.Operator) -> json.string("operator")
    None -> json.null()
  }
}

/// The body names the new role, `null` for none, and the last change of this
/// person that the caller saw.
pub fn put_member(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [team, member] -> {
      use body <- wisp.require_json(request)
      let role =
        decode.then(decode.string, fn(name) {
          case name {
            "member" -> decode.success(rights.Member)
            "lead" -> decode.success(rights.Lead)
            _ -> decode.failure(rights.Member, "Role")
          }
        })
      let decoder = {
        use role <- decode.field("role", decode.optional(role))
        use seen <- decode.field("seen", decode.int)
        decode.success(#(role, seen))
      }
      case decode.run(body, decoder) {
        Error(_) -> reply.problem("invalid_body", 422)
        Ok(#(role, seen)) ->
          case team_roles.change(context, person, team, member, role, seen) {
            Ok(Nil) -> wisp.response(204)
            Error(why) -> unchanged(why)
          }
      }
    }
    _ -> wisp.not_found()
  }
}

fn unchanged(why: team_roles.Unchanged) -> Response {
  case why {
    team_roles.Rights(refusal) -> refuse(refusal)
    team_roles.People(refusal) -> refuse_people(refusal)
    team_roles.NotActive -> reply.problem("person_not_active", 422)
    team_roles.Database(storage.Unavailable) -> reply.problem("try_again", 503)
    team_roles.Database(storage.Constraint(_) as failure)
    | team_roles.Database(storage.Defect(_) as failure) ->
      reply.defect("teams: " <> string.inspect(failure))
  }
}

fn refuse(refusal: rights.Refusal) -> Response {
  case refusal {
    rights.NotFound | rights.Denied -> reply.problem("unknown_team", 404)
    rights.Invalid(field:) ->
      reply.ok(
        [#("error", json.string("invalid")), #("field", json.string(field))],
        422,
      )
    rights.TeamExists -> reply.problem("team_exists", 409)
    rights.RoleChanged -> reply.problem("role_changed", 409)
    rights.TryAgain -> reply.problem("try_again", 503)
    rights.LastAdministrator | rights.AdministratorExists ->
      reply.defect("teams: unexpected refusal")
    rights.Failed(detail:) -> reply.defect("rights: " <> detail)
  }
}

fn refuse_people(refusal: people.Refusal) -> Response {
  case refusal {
    people.TryAgain(detail:) -> {
      wisp.log_warning("teams without an answer about people: " <> detail)
      reply.problem("try_again", 503)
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
