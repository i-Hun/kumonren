//// Slice: a frame of the websocket becomes a message that waits, or changes
//// one. It is kept before Slack is told that the hub has it.

import gleam/json
import gleam/option.{type Option}
import gleam/result
import mattermost/ports.{type Failure}
import mattermost/slack/event
import mattermost/slack/postgres
import pog

/// What to send back, and whether the connection is at its end.
pub type Heard {
  Heard(reply: Option(String), closing: Bool)
}

pub type NotHeard {
  Unreadable
  NotKept(Failure)
}

pub fn receive(db: pog.Connection, frame: String) -> Result(Heard, NotHeard) {
  use event.Frame(ack:, news:) <- result.try(
    event.read(frame) |> result.replace_error(Unreadable),
  )
  let kept = case news {
    event.Posted(post_id:, channel_id:, user_id:, message:, files:) ->
      postgres.keep(db, post_id, channel_id, user_id, message, encode(files))
    event.Edited(post_id:, message:) -> postgres.edit(db, post_id, message)
    event.Deleted(post_id:) -> postgres.drop(db, post_id)
    event.Closing | event.Nothing -> Ok(Nil)
  }
  use _ <- result.map(result.map_error(kept, NotKept))
  let reply =
    option.map(ack, fn(id) {
      json.object([#("envelope_id", json.string(id))]) |> json.to_string
    })
  Heard(reply:, closing: news == event.Closing)
}

fn encode(files: List(event.Attached)) -> String {
  json.array(files, fn(file) {
    json.object([
      #("id", json.string(file.id)),
      #("name", json.string(file.name)),
      #("size", json.int(file.bytes)),
    ])
  })
  |> json.to_string
}
