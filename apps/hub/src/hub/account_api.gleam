//// What a person settles about their own account in the public API: the link to
//// Mattermost and the permission to work while they are away. A hub without the
//// feature has no such thing.

import gleam/dynamic/decode
import gleam/json
import gleam/option.{None, Some}
import gleam/string
import hub/context.{type Context}
import hub/mattermost/account
import hub/reply
import mattermost
import people.{type Person}
import wisp.{type Request, type Response}

/// A code that links the account of the caller when they send it to the bot.
pub fn link_code(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use store <- with_mattermost(context)
  case account.code(context, store, person) {
    Ok(code) -> reply.ok([#("code", json.string(code))], 200)
    Error(account.NotChanged) -> reply.problem("try_again", 503)
  }
}

/// The bot does not know the caller after this.
pub fn unlink(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use store <- with_mattermost(context)
  case account.unlink(context, store, person) {
    Ok(Nil) -> wisp.response(204)
    Error(account.NotChanged) -> reply.problem("try_again", 503)
  }
}

fn with_mattermost(
  context: Context,
  next: fn(mattermost.Store) -> Response,
) -> Response {
  case context.mattermost {
    Some(configured) -> next(configured.store)
    None -> wisp.response(404)
  }
}

/// Whether the caller let the agent work for them while they are away.
pub fn background(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use background <- with_background(context, person)
  case background.grant(person.id) {
    Ok(grant) -> {
      let name = case grant {
        people.Absent -> "absent"
        people.Given -> "given"
        people.Withdrawn -> "withdrawn"
      }
      reply.ok([#("grant", json.string(name))], 200)
    }
    Error(refusal) -> failed(refusal)
  }
}

/// `true` only takes a withdrawal back: the grant itself is given at the
/// provider.
pub fn put_background(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use background <- with_background(context, person)
  use body <- wisp.require_json(request)
  case decode.run(body, decode.at(["allowed"], decode.bool)) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(allowed) -> {
      let changed = case allowed {
        True -> background.allow_grant(person.id)
        False -> background.withdraw_grant(person.id)
      }
      case changed {
        Ok(Nil) -> wisp.response(204)
        Error(refusal) -> failed(refusal)
      }
    }
  }
}

/// The local user has no company sign-in, also in a hub of a company.
fn with_background(
  context: Context,
  person: Person,
  next: fn(people.Background) -> Response,
) -> Response {
  case context.company, person == people.local_user {
    Some(_), False -> next(people.background(context.people, context.company))
    _, _ -> wisp.response(404)
  }
}

/// The module `people` writes each change to the action log.
fn failed(refusal: people.Refusal) -> Response {
  wisp.log_warning("background grant: " <> string.inspect(refusal))
  reply.problem("try_again", 503)
}
