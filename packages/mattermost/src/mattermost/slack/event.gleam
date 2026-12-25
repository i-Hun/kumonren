//// A frame of Socket Mode: what Slack delivers over the websocket of the hub.
//// Only messages of people in direct channels are taken.

import gleam/dynamic/decode.{type Decoder}
import gleam/json
import gleam/option.{type Option, None, Some}
import gleam/string
import mattermost/slack/text

/// `ack` is the id that Slack waits for; without it the frame needs no answer.
pub type Frame {
  Frame(ack: Option(String), news: News)
}

pub type News {
  /// A message. `channel_id` of one in a thread is `<channel>:<thread>`.
  Posted(
    post_id: String,
    channel_id: String,
    user_id: String,
    message: String,
    files: List(Attached),
  )
  Edited(post_id: String, message: String)
  Deleted(post_id: String)
  /// Slack is about to close the connection.
  Closing
  Nothing
}

/// A file of a message.
pub type Attached {
  Attached(id: String, name: String, bytes: Int)
}

pub fn read(frame: String) -> Result(Frame, json.DecodeError) {
  json.parse(frame, {
    use kind <- decode.field("type", decode.string)
    use ack <- decode.optional_field(
      "envelope_id",
      None,
      decode.map(decode.string, Some),
    )
    case kind {
      "events_api" -> {
        use news <- decode.subfield(["payload", "event"], event())
        decode.success(Frame(ack:, news:))
      }
      "disconnect" -> decode.success(Frame(ack:, news: Closing))
      _ -> decode.success(Frame(ack:, news: Nothing))
    }
  })
}

fn event() -> Decoder(News) {
  use kind <- decode.field("type", decode.string)
  use place <- optional_text("channel_type")
  case kind, place {
    "message", "im" -> {
      use subtype <- optional_text("subtype")
      use bot <- optional_text("bot_id")
      case subtype {
        "" | "file_share" | "thread_broadcast" if bot == "" -> posted()
        "message_changed" -> edited()
        "message_deleted" -> deleted()
        _ -> decode.success(Nothing)
      }
    }
    _, _ -> decode.success(Nothing)
  }
}

fn optional_text(name: String, next: fn(String) -> Decoder(a)) -> Decoder(a) {
  decode.optional_field(name, "", decode.string, next)
}

fn posted() -> Decoder(News) {
  use channel <- decode.field("channel", decode.string)
  use user_id <- decode.field("user", decode.string)
  use ts <- decode.field("ts", decode.string)
  use message <- optional_text("text")
  use thread <- optional_text("thread_ts")
  use files <- decode.optional_field("files", [], decode.list(attached()))
  let channel_id = case thread {
    "" -> channel
    _ -> channel <> ":" <> thread
  }
  decode.success(Posted(
    post_id: post_id(channel, ts),
    channel_id:,
    user_id:,
    message: text.plain(message),
    files:,
  ))
}

fn edited() -> Decoder(News) {
  use channel <- decode.field("channel", decode.string)
  use ts <- decode.subfield(["message", "ts"], decode.string)
  use message <- decode.subfield(["message"], {
    use written <- optional_text("text")
    use subtype <- optional_text("subtype")
    decode.success(#(written, subtype))
  })
  let id = post_id(channel, ts)
  decode.success(case message {
    // A deleted message that has replies stays as a "tombstone".
    #(_, "tombstone") -> Deleted(id)
    #(written, _) -> Edited(id, text.plain(written))
  })
}

fn deleted() -> Decoder(News) {
  use channel <- decode.field("channel", decode.string)
  use ts <- decode.field("deleted_ts", decode.string)
  decode.success(Deleted(post_id(channel, ts)))
}

/// A file that Slack no longer shows has no name or size; it cannot be read
/// later either.
fn attached() -> Decoder(Attached) {
  use id <- decode.field("id", decode.string)
  use name <- decode.optional_field("name", "file", decode.string)
  use bytes <- decode.optional_field("size", 0, decode.int)
  decode.success(Attached(id:, name:, bytes:))
}

/// A time of Slack is unique in its channel only. The id is also the key of the
/// request, which takes letters, digits, `-` and `_`.
fn post_id(channel: String, ts: String) -> String {
  channel <> "-" <> string.replace(ts, ".", "_")
}
