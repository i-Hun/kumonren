//// Display identity is visible only to the team's own members.

import gleam/dynamic/decode
import gleam/json
import gleam/option.{None, Some}
import hub/context.{type Context}
import hub/reply
import hub/team_scope
import people.{type Person}
import rights
import wisp.{type Request, type Response}

pub fn index(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  case rights.team_profiles(context.database, person.id, None) {
    Ok(teams) ->
      reply.ok(
        [#("teams", json.array(teams, fn(team) { json.object(fields(team)) }))],
        200,
      )
    Error(refusal) -> team_scope.refuse(refusal)
  }
}

pub fn read(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [team] ->
      case rights.team_profiles(context.database, person.id, Some(team)) {
        Ok([profile]) -> reply.ok(fields(profile), 200)
        Ok(_) -> reply.problem("unknown_team", 404)
        Error(refusal) -> team_scope.refuse(refusal)
      }
    _ -> wisp.not_found()
  }
}

pub fn put(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [team] -> {
      use body <- wisp.require_json(request)
      let decoder = {
        use name <- decode.field("name", decode.string)
        use mark <- decode.field("mark", decode.string)
        decode.success(#(name, mark))
      }
      case decode.run(body, decoder) {
        Error(_) -> reply.problem("invalid_body", 422)
        Ok(#(name, mark)) ->
          case
            rights.put_team_profile(
              context.database,
              person: person.id,
              team:,
              name:,
              mark:,
            )
          {
            Ok(profile) -> reply.ok(fields(profile), 200)
            Error(refusal) -> team_scope.refuse(refusal)
          }
      }
    }
    _ -> wisp.not_found()
  }
}

fn fields(profile: rights.TeamProfile) -> List(#(String, json.Json)) {
  [
    #("slug", json.string(profile.slug)),
    #("name", json.string(profile.name)),
    #("mark", json.string(profile.mark)),
    #("may_edit", json.bool(profile.may_edit)),
  ]
}
