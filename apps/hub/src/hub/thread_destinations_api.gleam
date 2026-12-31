//// The threads where the output of a team may be posted. Only an administrator
//// adds or removes one; an auditor reads them too, and a member of a team reads
//// those of the team.

import audit
import gleam/bit_array
import gleam/crypto
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/mattermost/log
import hub/person_answers
import hub/record
import hub/reply
import hub/team_roles
import mattermost
import mattermost_destinations as destinations
import people.{type Person}
import rights
import wisp.{type Request, type Response}

pub fn index(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  case wisp.get_query(request) |> list.key_find("team") {
    Error(Nil) -> {
      use <- permitted(context, person, person_answers.require_reviewer)
      listed(context, None)
    }
    Ok(team) ->
      case context.conversations.may_use(person.id, "team/" <> team) {
        Ok(_) -> listed(context, Some(team))
        Error(rights.TryAgain) -> reply.problem("try_again", 503)
        Error(rights.NotFound)
        | Error(rights.Denied)
        | Error(rights.Invalid(..))
        | Error(rights.TeamExists)
        | Error(rights.RoleChanged)
        | Error(rights.LastAdministrator)
        | Error(rights.AdministratorExists)
        | Error(rights.Failed(..)) -> {
          use <- permitted(context, person, person_answers.require_reviewer)
          listed(context, Some(team))
        }
      }
  }
}

fn listed(context: Context, team: Option(String)) -> Response {
  case destinations.list(context.database, team) |> log.failed("the threads") {
    Ok(found) -> reply.ok([#("destinations", json.array(found, view))], 200)
    Error(_) -> reply.problem("try_again", 503)
  }
}

fn view(destination: destinations.Destination) -> json.Json {
  let chat =
    mattermost.surface_named(destination.surface)
    |> option.map(mattermost.surface_name)
    |> option.unwrap(destination.surface)
  json.object([
    #("id", json.string(destination.id)),
    #("chat", json.string(chat)),
    #("channel", json.string(destination.room)),
    #("channel_name", json.string(destination.room_name)),
    #("thread", json.string(destination.root)),
    #("team", json.string(destination.team)),
  ])
}

pub fn create(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use <- administered(context, person)
  use body <- wisp.require_json(request)
  let decoder = {
    use channel <- decode.field("channel", decode.string)
    use thread <- decode.field("thread", decode.string)
    use team <- decode.field("team", decode.string)
    decode.success(#(channel, thread, team))
  }
  case decode.run(body, decoder) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(#(channel, thread, team)) -> {
      use <- known_team(context, person, team)
      add(context, person, channel, thread, team)
    }
  }
}

fn add(
  context: Context,
  person: Person,
  channel: String,
  thread: String,
  team: String,
) -> Response {
  let id =
    crypto.strong_random_bytes(16)
    |> bit_array.base16_encode
    |> string.lowercase
  let added =
    destinations.add(
      context.database,
      id:,
      room: channel,
      root: thread,
      team:,
      added_by: person.id,
    )
  case added {
    Ok(id) -> {
      changed(context, person, id)
      reply.ok([#("id", json.string(id))], 200)
    }
    Error(destinations.UnsupportedChat) ->
      reply.problem("unsupported_chat", 422)
    Error(destinations.UnknownRoom) | Error(destinations.InvalidThread) ->
      reply.problem("invalid_destination", 422)
    Error(destinations.NotStored(_)) -> reply.problem("try_again", 503)
  }
}

pub fn remove(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use <- administered(context, person)
  case values {
    [id] ->
      case destinations.remove(context.database, id) {
        Ok(True) -> {
          changed(context, person, id)
          wisp.response(204)
        }
        Ok(False) -> wisp.response(404)
        Error(_) -> reply.problem("try_again", 503)
      }
    _ -> wisp.response(404)
  }
}

fn changed(context: Context, person: Person, id: String) -> Nil {
  record.keep(
    context,
    record.action(
      audit.Person(person.id),
      None,
      "thread_destinations.changed",
      "thread_destinations/" <> id,
      audit.Done,
    ),
  )
}

fn known_team(
  context: Context,
  person: Person,
  team: String,
  next: fn() -> Response,
) -> Response {
  case
    team_roles.management(context, person)
    |> result.map(fn(found) { list.contains(found.teams, team) })
  {
    Ok(True) -> next()
    Ok(False) -> reply.problem("invalid_destination", 422)
    Error(_) -> reply.problem("try_again", 503)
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
