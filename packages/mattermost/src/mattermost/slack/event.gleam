//// A frame of Socket Mode: what Slack delivers over the websocket of the hub.
//// Direct and shared channel messages are kept separately.

import gleam/dynamic/decode.{type Decoder}
import gleam/json
import gleam/option.{type Option, None, Some}
import mattermost/slack/message
import mattermost/slack/text

/// `ack` is the id that Slack waits for; without it the frame needs no answer.
pub type Frame {
  Frame(ack: Option(String), news: News)
}

pub type News {
  /// A message, or a press of a button. `channel_id` of one in a thread is `<channel>:<thread>`.
  Posted(
    post_id: String,
    channel_id: String,
    user_id: String,
    message: String,
    files: List(Attached),
  )
  /// A shared channel message, with its text still in Slack's native syntax.
  Shared(
    room: String,
    root: String,
    id: String,
    sender: String,
    text: String,
    written_ms: Int,
    files: List(Attached),
  )
  Edited(post_id: String, message: String)
  Deleted(post_id: String)
  SharedEdit(post_id: String, text: String)
  SharedDelete(post_id: String)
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
      "interactive" -> {
        use news <- decode.field(
          "payload",
          decode.one_of(pressed(), [decode.success(Nothing)]),
        )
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
        "message_changed" ->
          edited(fn(id, text) { Edited(id, text.plain(text)) }, Deleted)
        "message_deleted" -> deleted(Deleted)
        _ -> decode.success(Nothing)
      }
    }
    "message", "channel" | "message", "group" -> {
      use subtype <- optional_text("subtype")
      case subtype {
        "message_changed" ->
          decode.one_of(edited(SharedEdit, SharedDelete), [
            decode.success(Nothing),
          ])
        "message_deleted" ->
          decode.one_of(deleted(SharedDelete), [decode.success(Nothing)])
        _ -> shared()
      }
    }
    _, _ -> decode.success(Nothing)
  }
}

fn optional_text(name: String, next: fn(String) -> Decoder(a)) -> Decoder(a) {
  decode.optional_field(name, "", decode.string, next)
}

fn shared() -> Decoder(News) {
  use human <- decode.then(message.human())
  case human {
    False -> decode.success(Nothing)
    True -> {
      use room <- decode.field("channel", decode.string)
      use sender <- decode.field("user", decode.string)
      use ts <- decode.field("ts", decode.string)
      use written <- optional_text("text")
      use thread <- optional_text("thread_ts")
      // A file that cannot be read must not lose the mention.
      use files <- decode.optional_field(
        "files",
        [],
        decode.one_of(sent_by(sender), [decode.success([])]),
      )
      use written_ms <- decode.then(message.millis(ts))
      let root = case thread {
        "" -> ts
        _ -> thread
      }
      decode.success(Shared(
        room,
        root,
        message.id(room, ts),
        sender,
        written,
        written_ms,
        files,
      ))
    }
  }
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
    post_id: message.id(channel, ts),
    channel_id:,
    user_id:,
    message: text.plain(message),
    files:,
  ))
}

/// A button of the bot, which it shows only in a direct channel. A press is the
/// message that the button sends.
fn pressed() -> Decoder(News) {
  use channel <- decode.subfield(["channel", "id"], decode.string)
  use user_id <- decode.subfield(["user", "id"], decode.string)
  use thread <- decode.then(decode.optionally_at(
    ["message", "thread_ts"],
    "",
    decode.string,
  ))
  use presses <- decode.field(
    "actions",
    decode.list({
      use value <- decode.field("value", decode.string)
      use ts <- decode.field("action_ts", decode.string)
      decode.success(#(value, ts))
    }),
  )
  let channel_id = case thread {
    "" -> channel
    _ -> channel <> ":" <> thread
  }
  decode.success(case channel, presses {
    "D" <> _, [#(value, ts), ..] ->
      Posted(
        post_id: message.id(channel <> "-press", ts),
        channel_id:,
        user_id:,
        message: value,
        files: [],
      )
    _, _ -> Nothing
  })
}

fn edited(
  change: fn(String, String) -> News,
  drop: fn(String) -> News,
) -> Decoder(News) {
  use channel <- decode.field("channel", decode.string)
  use ts <- decode.subfield(["message", "ts"], decode.string)
  use message <- decode.subfield(["message"], {
    use written <- optional_text("text")
    use subtype <- optional_text("subtype")
    decode.success(#(written, subtype))
  })
  let id = message.id(channel, ts)
  decode.success(case message {
    // A deleted message that has replies stays as a "tombstone".
    #(_, "tombstone") -> drop(id)
    #(written, _) -> change(id, written)
  })
}

fn deleted(drop: fn(String) -> News) -> Decoder(News) {
  use channel <- decode.field("channel", decode.string)
  use ts <- decode.field("deleted_ts", decode.string)
  decode.success(drop(message.id(channel, ts)))
}

/// A file that Slack no longer shows has no name or size; it cannot be read
/// later either.
fn attached() -> Decoder(Attached) {
  use id <- decode.field("id", decode.string)
  use name <- decode.optional_field("name", "file", decode.string)
  use bytes <- decode.optional_field("size", 0, decode.int)
  decode.success(Attached(id:, name:, bytes:))
}

/// The files that the sender uploaded. An entry that cannot be read, or that
/// does not say it is theirs, is left out alone.
fn sent_by(sender: String) -> Decoder(List(Attached)) {
  let one = {
    use file <- decode.then(attached())
    use uploader <- optional_text("user")
    decode.success(case uploader == sender {
      True -> Some(file)
      False -> None
    })
  }
  decode.list(decode.one_of(one, [decode.success(None)]))
  |> decode.map(option.values)
}
