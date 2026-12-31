//// Which channels of the chat a team shares with the bot. Only an
//// administrator changes it, and an auditor reads it too; a hub without such a chat has no such
//// thing.

import audit
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/context.{type Context}
import hub/mattermost/log
import hub/person_answers
import hub/record
import hub/reply
import hub/team_roles
import mattermost
import mattermost_rooms as rooms
import people.{type Person}
import rights
import wisp.{type Request, type Response}

pub fn show(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use <- permitted(context, person, person_answers.require_reviewer)
  let found = {
    use known <- result.try(refresh(context))
    use enabled <- result.try(rooms.is_sharing(context.database))
    use found <- result.map(case known {
      True -> rooms.list(context.database)
      False -> Ok([])
    })
    #(enabled, found)
  }
  case found |> log.failed("the shared channels") {
    Ok(#(enabled, found)) ->
      reply.ok(
        [
          #("enabled", json.bool(enabled)),
          #("channels", json.array(found, channel)),
        ],
        200,
      )
    Error(_) -> reply.problem("try_again", 503)
  }
}

fn refresh(context: Context) -> Result(Bool, mattermost.Failure) {
  case context.pushed_rooms {
    None -> Ok(True)
    Some(chat) -> rooms.refresh(context.database, chat)
  }
}

fn channel(room: rooms.Room) -> json.Json {
  json.object([
    #("id", json.string(room.id)),
    #("name", json.string(room.name)),
    #("private", json.bool(room.private)),
    #("allowed", json.bool(room.allowed)),
    #("team", json.nullable(room.team, json.string)),
  ])
}

pub fn switch(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use <- administered(context, person)
  use body <- wisp.require_json(request)
  case decode.run(body, decode.at(["enabled"], decode.bool)) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(enabled) ->
      case rooms.set_sharing(context.database, enabled) {
        Ok(Nil) -> changed(context, person, "shared_chats")
        Error(_) -> reply.problem("try_again", 503)
      }
  }
}

pub fn put_channel(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use <- administered(context, person)
  use body <- wisp.require_json(request)
  let decoder = {
    use allowed <- decode.field("allowed", decode.bool)
    use team <- decode.optional_field(
      "team",
      None,
      decode.optional(decode.string),
    )
    decode.success(#(allowed, team))
  }
  case values, decode.run(body, decoder) {
    [id], Ok(#(True, team)) -> {
      use <- known_team(context, person, team)
      stored(context, person, id, rooms.allow(context.database, id, team))
    }
    [id], Ok(#(False, _)) ->
      stored(context, person, id, rooms.disallow(context.database, id))
    [_], Error(_) -> reply.problem("invalid_body", 422)
    _, _ -> wisp.response(404)
  }
}

fn stored(
  context: Context,
  person: Person,
  id: String,
  done: Result(Bool, a),
) -> Response {
  case done {
    Ok(True) -> changed(context, person, "shared_chats/" <> id)
    Ok(False) -> wisp.response(404)
    Error(_) -> reply.problem("try_again", 503)
  }
}

fn changed(context: Context, person: Person, target: String) -> Response {
  record.keep(
    context,
    record.action(
      audit.Person(person.id),
      None,
      "shared_chats.changed",
      target,
      audit.Done,
    ),
  )
  wisp.response(204)
}

fn known_team(
  context: Context,
  person: Person,
  team: Option(String),
  next: fn() -> Response,
) -> Response {
  case team {
    None -> next()
    Some(team) ->
      case team_roles.management(context, person) {
        Ok(rights.Management(teams:, ..)) ->
          case list.contains(teams, team) {
            True -> next()
            False -> reply.problem("invalid_body", 422)
          }
        Error(_) -> reply.problem("try_again", 503)
      }
  }
}

fn administered(
  context: Context,
  person: Person,
  next: fn() -> Response,
) -> Response {
  let require = fn(store, person) {
    rights.require_administrator(store, person:)
  }
  permitted(context, person, require, next)
}

fn permitted(
  context: Context,
  person: Person,
  require: fn(rights.Store, String) -> Result(Nil, rights.Refusal),
  next: fn() -> Response,
) -> Response {
  case context.rooms, context.pushed_rooms {
    None, None -> wisp.response(404)
    Some(_), _ | _, Some(_) ->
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
        | Error(rights.AdministratorExists) -> reply.problem("denied", 403)
      }
  }
}
