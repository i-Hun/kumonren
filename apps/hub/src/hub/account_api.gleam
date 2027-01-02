//// What a person settles about their own account in the public API: the links to
//// the chats and the permission to work while they are away. A hub without the
//// feature has no such thing.

import gleam/bool
import gleam/dynamic/decode
import gleam/http.{type Method, Delete, Get, Post, Put}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/time/calendar
import gleam/time/timestamp
import hub/card_thread_api
import hub/context.{type Context, type Mattermost}
import hub/keys_api
import hub/mattermost/account
import hub/reply
import hub/shared_chats_api
import hub/thread_destinations_api
import mattermost
import people.{type Person}
import people_background as away
import wisp.{type Request, type Response}

/// The routes of the chat: the link of a person, and the shared channels.
pub fn chat_operations() -> List(
  #(
    Method,
    List(String),
    fn(Request, Context, Person, List(String)) -> Response,
  ),
) {
  [
    #(Post, ["mattermost", "code"], link_code),
    #(Get, ["mattermost"], not_sent),
    #(Delete, ["mattermost"], unlink),
    #(Get, ["thread-destinations"], thread_destinations_api.index),
    #(Post, ["thread-destinations"], thread_destinations_api.create),
    #(Delete, ["thread-destinations", "{id}"], thread_destinations_api.remove),
    // Only the board of a team has a thread to post a card to.
    #(
      Post,
      ["teams", "{team}", "board", "{task}", "thread"],
      card_thread_api.post,
    ),
    #(Get, ["shared-chats"], shared_chats_api.show),
    #(Put, ["shared-chats"], shared_chats_api.switch),
    #(
      Put,
      ["shared-chats", "channels", "{channel}"],
      shared_chats_api.put_channel,
    ),
  ]
}

/// A code that links the account of the caller when they send it to the bot.
pub fn link_code(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use bot, _ <- with_chats(context)
  // The code is good on any of them.
  case account.code(context, bot, person) {
    Ok(code) -> reply.ok([#("code", json.string(code))], 200)
    Error(account.NotChanged) -> reply.problem("try_again", 503)
  }
}

/// The chats of the installation, what did not reach the account of the caller,
/// and in which conversation it is. Only WhatsApp holds messages back.
pub fn not_sent(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use bot, others <- with_chats(context)
  let chats =
    json.array([bot, ..others], fn(bot) {
      let surface = bot.api.surface
      json.object([
        #("chat", json.string(mattermost.conversation(surface))),
        #("name", json.string(mattermost.surface_name(surface))),
      ])
    })
  case mattermost.whatsapp_not_sent(context.database, person.id) {
    Ok(None) -> reply.ok([#("not_sent", json.null()), #("chats", chats)], 200)
    Ok(Some(held)) -> {
      let chat = mattermost.conversation(mattermost.on_whatsapp)
      let conversation =
        context.conversations.find(person.id, chat) |> option.from_result
      let found = not_sent_json(held, conversation)
      reply.ok([#("not_sent", found), #("chats", chats)], 200)
    }
    Error(_) -> reply.problem("try_again", 503)
  }
}

fn not_sent_json(
  held: mattermost.NotSent,
  conversation: Option(String),
) -> json.Json {
  let since =
    timestamp.from_unix_seconds(held.since_ms / 1000)
    |> timestamp.to_rfc3339(calendar.utc_offset)
  json.object([
    #("why", json.string(held.why)),
    #("since", json.string(since)),
    #("conversation", json.nullable(conversation, json.string)),
  ])
}

/// The bot of the chat `chat`, or of every chat without this parameter, does not
/// know the caller after this.
pub fn unlink(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use bot, others <- with_chats(context)
  let named = list.key_find(wisp.get_query(request), "chat")
  let bots =
    list.filter([bot, ..others], fn(bot) {
      let name = mattermost.conversation(bot.api.surface)
      result.unwrap(named, name) == name
    })
  use <- bool.guard(bots == [], wisp.response(404))
  case list.try_each(bots, account.unlink(context, _, person)) {
    Ok(Nil) -> wisp.response(204)
    Error(account.NotChanged) -> reply.problem("try_again", 503)
  }
}

fn with_chats(
  context: Context,
  next: fn(Mattermost, List(Mattermost)) -> Response,
) -> Response {
  case context.chats {
    [first, ..others] -> next(first, others)
    [] -> wisp.response(404)
  }
}

/// Whether the caller let the agent work for them while they are away.
pub fn background(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use <- with_background(context, person)
  case keys_api.usable_grant(context, person) {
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
  use <- with_background(context, person)
  use body <- wisp.require_json(request)
  case decode.run(body, decode.at(["allowed"], decode.bool)) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(allowed) -> {
      let changed = case allowed {
        True -> away.allow_grant(context.people, person.id)
        False -> away.withdraw_grant(context.people, person.id)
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
  next: fn() -> Response,
) -> Response {
  case context.company, person == people.local_user {
    Some(_), False -> next()
    _, _ -> wisp.response(404)
  }
}

/// The module `people` writes each change to the action log.
fn failed(refusal: people.Refusal) -> Response {
  wisp.log_warning("background grant: " <> string.inspect(refusal))
  reply.problem("try_again", 503)
}
