//// Which channels of the chats a team shares with the bot. Only an
//// administrator changes it, and an auditor reads it too; a hub without such a
//// chat has no such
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
import pog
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
    use found <- result.map(rooms.list(context.database))
    let found =
      list.filter(found, fn(room) { list.contains(known, room.surface) })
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

/// The chats whose channels are known now. Those of a chat that the hub had
/// before are not among them.
fn refresh(context: Context) -> Result(List(String), mattermost.Failure) {
  use pushed <- result.map(
    list.try_map(context.pushed_rooms, fn(chat) {
      use known <- result.map(rooms.refresh(context.database, chat))
      let surface = case chat {
        rooms.Slack(..) -> mattermost.on_slack
        rooms.Telegram -> mattermost.on_telegram
      }
      #(known, surface)
    }),
  )
  let polled = #(context.rooms != None, mattermost.on_mattermost)
  use #(known, surface) <- list.filter_map([polled, ..pushed])
  case known {
    True -> Ok(mattermost.conversation(surface))
    False -> Error(Nil)
  }
}

fn channel(room: rooms.Room) -> json.Json {
  json.object([
    #("id", json.string(room.id)),
    #("name", json.string(room.name)),
    #("chat", json.string(chat_name(room.surface))),
    #("private", json.bool(room.private)),
    #("allowed", json.bool(room.allowed)),
    #("team", json.nullable(room.team, json.string)),
    #("files", json.bool(room.files)),
    #("approval", json.bool(room.approval)),
  ])
}

fn chat_name(word: String) -> String {
  mattermost.surface_named(word)
  |> option.map(mattermost.surface_name)
  |> option.unwrap(word)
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
    use files <- decode.optional_field(
      "files",
      None,
      decode.optional(decode.bool),
    )
    use approval <- decode.optional_field(
      "approval",
      None,
      decode.optional(decode.bool),
    )
    decode.success(#(allowed, team, files, approval))
  }
  case values, decode.run(body, decoder) {
    [id], Ok(#(True, team, files, approval)) -> {
      use <- known_team(context, person, team)
      stored(context, person, id, allow(context, id, team, files, approval))
    }
    [id], Ok(#(False, _, _, _)) ->
      stored(context, person, id, rooms.disallow(context.database, id))
    [_], Error(_) -> reply.problem("invalid_body", 422)
    _, _ -> wisp.response(404)
  }
}

/// Without a word on a setting the channel keeps what it had.
fn allow(
  context: Context,
  id: String,
  team: Option(String),
  files: Option(Bool),
  approval: Option(Bool),
) -> Result(Bool, mattermost.Failure) {
  use allowed <- result.try(rooms.allow(context.database, id, team))
  use allowed <- result.try(set(context, id, allowed, files, rooms.set_files))
  set(context, id, allowed, approval, rooms.set_approval)
}

fn set(
  context: Context,
  id: String,
  allowed: Bool,
  wanted: Option(Bool),
  write: fn(pog.Connection, String, Bool) -> Result(Bool, mattermost.Failure),
) -> Result(Bool, mattermost.Failure) {
  case wanted {
    Some(on) if allowed -> write(context.database, id, on)
    Some(_) | None -> Ok(allowed)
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
    None, [] -> wisp.response(404)
    _, _ ->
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
