//// The conversation of a shared thread, seen from outside its chat. Everybody in
//// the channel reads what the agent says there, so it takes in only what was
//// written in that thread.

import gleam/dict
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/reply
import mattermost_threads
import pog
import session_message
import sessions
import wisp.{type Response}

/// Asked before anything but the thread puts something into a conversation.
pub fn refuse(
  database: pog.Connection,
  session_id: String,
) -> Result(Nil, sessions.Refusal) {
  use channel <- result.try(channel_of(database, session_id))
  case channel {
    None -> Ok(Nil)
    Some(_) -> Error(sessions.SharedConversation)
  }
}

/// `refuse` for a route of the API: `next` runs only for a conversation that is
/// not shared.
pub fn guard(
  database: pog.Connection,
  session_id: String,
  next: fn() -> Response,
) -> Response {
  case refuse(database, session_id) {
    Ok(Nil) -> next()
    Error(refusal) -> reply.refuse(refusal)
  }
}

/// The name of the channel, none for a conversation that is not shared.
pub fn channel(
  database: pog.Connection,
  session_id: String,
  next: fn(Option(String)) -> Response,
) -> Response {
  case channel_of(database, session_id) {
    Ok(channel) -> next(channel)
    Error(refusal) -> reply.refuse(refusal)
  }
}

fn channel_of(
  database: pog.Connection,
  session_id: String,
) -> Result(Option(String), sessions.Refusal) {
  mattermost_threads.channels(database, [session_id])
  |> result.map(fn(found) { dict.get(found, session_id) |> option.from_result })
  |> result.map_error(session_message.failed)
}
