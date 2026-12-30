//// The frames of the Gateway of Discord, over which it delivers what people
//// write to the bot. The bot asks for direct messages only, so nothing that is
//// said in a server reaches the hub.

import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode.{type Decoder}
import gleam/json
import gleam/option.{type Option, None, Some}

/// The intent of direct messages: written, changed and deleted. Discord gives
/// the text of a message to its bot without a privileged intent.
const direct_messages = 4096

pub type Frame {
  /// How often to say that the hub is there, in milliseconds.
  Hello(interval_ms: Int)
  /// Discord has the last beat.
  Beaten
  /// Discord asks for a beat now.
  BeatNow
  /// Connect again and resume.
  Reconnect
  /// The session cannot go on; `resumable` when another try may still resume it.
  InvalidSession(resumable: Bool)
  /// Something happened. `sequence` is what a resume starts after.
  Dispatched(sequence: Int, news: News)
  Other
}

pub type News {
  /// A new session. `resume_url` is where to connect to resume it.
  Ready(session_id: String, resume_url: String)
  /// What was missed has been delivered again.
  Resumed
  Posted(
    post_id: String,
    channel_id: String,
    user_id: String,
    message: String,
    files: List(Attached),
  )
  Edited(post_id: String, message: String)
  Deleted(post_id: String)
  /// A person pressed a button of the bot. `message` is what it sends, and
  /// `token` is for the answer to Discord.
  Pressed(
    post_id: String,
    token: String,
    channel_id: String,
    user_id: String,
    message: String,
  )
  Nothing
}

/// A file of a message. `id` names the message too, because the address of a
/// file works only for a while and is read again from it.
pub type Attached {
  Attached(id: String, name: String, bytes: Int)
}

pub fn read(frame: String) -> Result(Frame, json.DecodeError) {
  json.parse(frame, {
    use op <- decode.field("op", decode.int)
    use data <- decode.optional_field("d", dynamic.nil(), decode.dynamic)
    case op {
      0 -> {
        use sequence <- decode.field("s", decode.int)
        use kind <- decode.field("t", decode.string)
        decode.success(Dispatched(sequence, news(kind, data)))
      }
      1 -> decode.success(BeatNow)
      7 -> decode.success(Reconnect)
      9 -> decode.success(InvalidSession(within(data, decode.bool, or: False)))
      10 -> {
        use interval <- decode.subfield(["d", "heartbeat_interval"], decode.int)
        decode.success(Hello(interval))
      }
      11 -> decode.success(Beaten)
      _ -> decode.success(Other)
    }
  })
}

fn within(data: Dynamic, decoder: Decoder(a), or other: a) -> a {
  case decode.run(data, decoder) {
    Ok(found) -> found
    Error(_) -> other
  }
}

/// An event that is not as expected is nothing: asking for it again would only
/// bring it again.
fn news(kind: String, data: Dynamic) -> News {
  case kind {
    "READY" -> within(data, ready(), or: Nothing)
    "RESUMED" -> Resumed
    "MESSAGE_CREATE" -> within(data, created(), or: Nothing)
    "MESSAGE_UPDATE" -> within(data, edited(), or: Nothing)
    "MESSAGE_DELETE" -> within(data, deleted(), or: Nothing)
    "INTERACTION_CREATE" -> within(data, pressed(), or: Nothing)
    _ -> Nothing
  }
}

/// A press in a direct channel, where Discord names the person as `user`.
fn pressed() -> Decoder(News) {
  use direct <- decode.then(direct())
  use kind <- decode.field("type", decode.int)
  use post_id <- decode.field("id", decode.string)
  use token <- decode.field("token", decode.string)
  use channel_id <- decode.field("channel_id", decode.string)
  use user_id <- decode.subfield(["user", "id"], decode.string)
  use message <- decode.subfield(["data", "custom_id"], decode.string)
  decode.success(case direct && kind == 3 {
    True -> Pressed(post_id:, token:, channel_id:, user_id:, message:)
    False -> Nothing
  })
}

fn ready() -> Decoder(News) {
  use session_id <- decode.field("session_id", decode.string)
  use resume_url <- decode.field("resume_gateway_url", decode.string)
  decode.success(Ready(session_id:, resume_url:))
}

/// A message of a person in a direct channel; anything else is nothing. Also
/// reads a message of the history of a channel.
pub fn created() -> Decoder(News) {
  use direct <- decode.then(direct())
  use kind <- decode.optional_field("type", 0, decode.int)
  use automated <- decode.then(automated())
  // 0 is a message and 19 a reply; the rest is written by Discord.
  case direct && !automated && { kind == 0 || kind == 19 } {
    False -> decode.success(Nothing)
    True -> {
      use post_id <- decode.field("id", decode.string)
      use channel_id <- decode.field("channel_id", decode.string)
      use user_id <- decode.subfield(["author", "id"], decode.string)
      use message <- decode.optional_field("content", "", decode.string)
      use files <- decode.optional_field(
        "attachments",
        [],
        decode.list(attached(channel_id <> "/" <> post_id)),
      )
      decode.success(Posted(post_id:, channel_id:, user_id:, message:, files:))
    }
  }
}

/// Without a server, and of the kind of a direct channel where one is named.
fn direct() -> Decoder(Bool) {
  use server <- decode.optional_field(
    "guild_id",
    None,
    decode.optional(decode.string),
  )
  use channel <- decode.optional_field("channel_type", 1, decode.int)
  decode.success(server == None && channel == 1)
}

/// A bot, a webhook or Discord itself.
fn automated() -> Decoder(Bool) {
  use bot <- decode.then(decode.optionally_at(
    ["author", "bot"],
    False,
    decode.bool,
  ))
  use system <- decode.then(decode.optionally_at(
    ["author", "system"],
    False,
    decode.bool,
  ))
  use hook <- decode.optional_field(
    "webhook_id",
    None,
    decode.map(decode.string, Some),
  )
  decode.success(bot || system || hook != None)
}

/// A change that names no text, such as a preview that was added, is nothing.
fn edited() -> Decoder(News) {
  use direct <- decode.then(direct())
  use post_id <- decode.field("id", decode.string)
  use message <- decode.optional_field(
    "content",
    None,
    decode.map(decode.string, Some),
  )
  decode.success(case direct, message {
    True, Some(message) -> Edited(post_id, message)
    _, _ -> Nothing
  })
}

fn deleted() -> Decoder(News) {
  use direct <- decode.then(direct())
  use post_id <- decode.field("id", decode.string)
  decode.success(case direct {
    True -> Deleted(post_id)
    False -> Nothing
  })
}

fn attached(message: String) -> Decoder(Attached) {
  use id <- decode.field("id", decode.string)
  use name <- decode.optional_field("filename", "file", decode.string)
  use bytes <- decode.optional_field("size", 0, decode.int)
  decode.success(Attached(id: message <> "/" <> id, name:, bytes:))
}

/// Opens a new session with the token of the bot.
pub fn identify(token: String) -> String {
  frame(
    2,
    json.object([
      #("token", json.string(token)),
      #("intents", json.int(direct_messages)),
      #(
        "properties",
        json.object([
          #("os", json.string("linux")),
          #("browser", json.string("kumonren")),
          #("device", json.string("kumonren")),
        ]),
      ),
    ]),
  )
}

/// Goes on with a session after what was last received.
pub fn resume(token: String, session_id: String, sequence: Int) -> String {
  frame(
    6,
    json.object([
      #("token", json.string(token)),
      #("session_id", json.string(session_id)),
      #("seq", json.int(sequence)),
    ]),
  )
}

pub fn beat(sequence: Option(Int)) -> String {
  frame(1, json.nullable(sequence, json.int))
}

fn frame(op: Int, data: json.Json) -> String {
  json.object([#("op", json.int(op)), #("d", data)]) |> json.to_string
}
