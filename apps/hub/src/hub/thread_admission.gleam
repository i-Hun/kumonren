//// Queues the result of a run for the thread destination of its schedule, in
//// the outbox of the chat of that thread. No account and no direct chat of a
//// person has a part in it.

import gleam/list
import gleam/option.{Some}
import gleam/result
import hub/context.{type Mattermost}
import mattermost
import mattermost_destinations as destinations
import mattermost_rooms as rooms
import pog
import triggers

/// The store could not be read or written.
pub type NotQueued {
  NotQueued
}

/// `post` names the result for good.
pub fn queue(
  transaction: pog.Connection,
  waiting: triggers.Waiting,
  destination_id: String,
  post post: String,
  session_id session_id: String,
  sequence sequence: Int,
  chats chats: List(Mattermost),
) -> Result(triggers.Delivery, NotQueued) {
  use found <- result.try(
    destinations.find(transaction, destination_id)
    |> result.replace_error(NotQueued),
  )
  let theirs =
    option.to_result(found, Nil)
    |> result.try(fn(destination) {
      case waiting.team == Some(destination.team) {
        True -> Ok(destination)
        False -> Error(Nil)
      }
    })
  case theirs {
    Ok(destination) -> {
      let bot =
        list.find(chats, fn(bot) {
          mattermost.conversation(bot.api.surface) == destination.surface
        })
      case bot {
        Error(Nil) -> Ok(triggers.Failed("no_chat"))
        Ok(bot) ->
          mattermost.accepted(
            mattermost.postgres(transaction, bot.api.surface),
            post,
            rooms.address(destination.room, destination.root),
            "",
            waiting.person_id,
            session_id,
            sequence,
          )
          |> result.replace(triggers.Pending(""))
          |> result.replace_error(NotQueued)
      }
    }
    Error(Nil) -> Ok(triggers.Failed("destination_denied"))
  }
}
