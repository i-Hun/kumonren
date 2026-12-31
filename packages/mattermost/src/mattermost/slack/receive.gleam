//// Slice: a frame of the websocket becomes a message that waits, or changes
//// one. It is kept before Slack is told that the hub has it.

import gleam/json
import gleam/list
import gleam/option.{type Option}
import gleam/result
import gleam/string
import mattermost/delivered
import mattermost/ports.{type Failure}
import mattermost/push
import mattermost/slack/event
import mattermost/surface
import pog

/// What to send back, and whether the connection is at its end.
pub type Heard {
  Heard(reply: Option(String), closing: Bool)
}

pub type NotHeard {
  Unreadable
  NotKept(Failure)
}

pub fn receive(
  database: pog.Connection,
  frame: String,
) -> Result(Heard, NotHeard) {
  use event.Frame(ack:, news:) <- result.try(
    event.read(frame) |> result.replace_error(Unreadable),
  )
  let kept = case news {
    event.Posted(post_id:, channel_id:, user_id:, message:, files:) -> {
      let files = list.map(files, attached)
      delivered.Kept(post_id:, channel_id:, user_id:, message:, files:)
      |> delivered.keep(database, surface.Slack, _, settle_ms: 0)
    }
    event.Shared(room:, root:, id:, sender:, text:, written_ms:, files:) ->
      case string.contains(text, "<@") {
        True ->
          list.map(files, attached)
          |> push.slack(database, room, root, id, sender, text, written_ms, _)
        False -> Ok(Nil)
      }
    event.Edited(post_id:, message:) ->
      delivered.edit(database, surface.Slack, post_id, message)
    event.Deleted(post_id:) -> delivered.drop(database, surface.Slack, post_id)
    event.SharedEdit(post_id:, text:) ->
      push.edit_slack(database, post_id, text)
    event.SharedDelete(post_id:) -> push.drop_slack(database, post_id)
    event.Closing | event.Nothing -> Ok(Nil)
  }
  use _ <- result.map(result.map_error(kept, NotKept))
  let reply =
    option.map(ack, fn(id) {
      json.object([#("envelope_id", json.string(id))]) |> json.to_string
    })
  Heard(reply:, closing: news == event.Closing)
}

fn attached(file: event.Attached) -> delivered.Attached {
  delivered.Attached(file.id, file.name, file.bytes)
}
