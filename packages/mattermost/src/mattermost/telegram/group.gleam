//// Group discovery and the text of a message, apart from private chat updates.

import gleam/bit_array
import gleam/bool
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import mattermost/telegram/text.{type Entity, Entity}

pub type Chat {
  Chat(id: String, title: String, private: Bool)
}

pub type Post {
  Post(
    id: String,
    sender: String,
    author: String,
    text: String,
    written_ms: Int,
  )
}

pub type Message {
  Message(
    topic: String,
    post: Post,
    entities: List(Entity),
    parent: String,
    embedded: Option(Post),
    /// The words are written under a file.
    captioned: Bool,
  )
}

pub fn chat() -> Decoder(Chat) {
  use kind <- decode.field("type", decode.string)
  use <- bool.guard(
    kind != "group" && kind != "supergroup",
    decode.failure(Chat("", "", True), "group chat"),
  )
  use id <- decode.field("id", decode.int)
  use title <- decode.field("title", decode.string)
  use username <- decode.optional_field("username", "", decode.string)
  decode.success(Chat(int.to_string(id), clean(title), username == ""))
}

pub fn message(chat: Chat) -> Decoder(Message) {
  decode.one_of(written(chat, "text", "entities", False), [
    written(chat, "caption", "caption_entities", True),
  ])
}

fn written(
  chat: Chat,
  words: String,
  marks: String,
  captioned: Bool,
) -> Decoder(Message) {
  use topic <- decode.then(topic())
  use post <- decode.then(post(words))
  use entities <- decode.optional_field(marks, [], decode.list(entity()))
  use reply <- decode.then(
    decode.one_of(
      {
        use parent <- decode.field("reply_to_message", reply(chat.id, topic))
        decode.success(parent)
      },
      [decode.success(#("", None))],
    ),
  )
  decode.success(Message(topic, post, entities, reply.0, reply.1, captioned))
}

fn reply(room: String, thread: String) -> Decoder(#(String, Option(Post))) {
  use chat <- decode.subfield(["chat", "id"], decode.int)
  use topic <- decode.then(topic())
  case int.to_string(chat) == room && topic == thread {
    False -> decode.success(#("", None))
    True -> {
      use id <- decode.field("message_id", decode.int)
      use embedded <- decode.then(
        decode.one_of(decode.map(post("text"), Some), [decode.success(None)]),
      )
      decode.success(#(int.to_string(id), embedded))
    }
  }
}

fn topic() -> Decoder(String) {
  use in_topic <- decode.optional_field("is_topic_message", False, decode.bool)
  case in_topic {
    False -> decode.success("")
    True -> {
      use id <- decode.field("message_thread_id", decode.int)
      decode.success(int.to_string(id))
    }
  }
}

fn post(words: String) -> Decoder(Post) {
  use id <- decode.field("message_id", decode.int)
  use sender <- decode.subfield(["from", "id"], decode.int)
  use bot <- decode.subfield(["from", "is_bot"], decode.bool)
  use first <- decode.subfield(["from", "first_name"], decode.string)
  use last <- decode.field("from", {
    use name <- decode.optional_field("last_name", "", decode.string)
    decode.success(name)
  })
  use text <- decode.field(words, decode.string)
  use written <- decode.field("date", decode.int)
  use as_chat <- decode.optional_field(
    "sender_chat",
    False,
    decode.success(True),
  )
  let post =
    Post(
      int.to_string(id),
      int.to_string(sender),
      clean(string.trim(first <> " " <> last)),
      text,
      written * 1000,
    )
  case bot || as_chat || clean(text) == "" {
    True -> decode.failure(post, "human text")
    False -> decode.success(post)
  }
}

fn entity() -> Decoder(Entity) {
  use kind <- decode.field("type", decode.string)
  use offset <- decode.field("offset", decode.int)
  use length <- decode.field("length", decode.int)
  decode.success(Entity(kind, offset, length))
}

pub fn clean(value: String) -> String {
  string.replace(value, "\u{0000}", "")
}

type InvalidSpan {
  InvalidSpan
}

pub fn needs_username(message: Message) -> Bool {
  list.any(message.entities, fn(found) {
    found.kind == "mention" || found.kind == "bot_command"
  })
}

/// Strip only matching entities, never a matching substring elsewhere. Offsets
/// apply to the untouched Telegram text, before removing any null characters.
pub fn request(message: Message, username: String) -> Option(String) {
  let raw = bit_array.from_string(message.post.text)
  let mention = bit_array.from_string("@" <> username)
  let stop = bit_array.from_string("/stop@" <> username)
  let addressed =
    list.filter_map(message.entities, fn(found) {
      use <- bool.guard(
        found.length <= 0
          || { found.kind != "mention" && found.kind != "bot_command" },
        Error(InvalidSpan),
      )
      use start <- result.try(byte_offset(raw, found.offset, 0))
      use end <- result.try(byte_offset(raw, found.offset + found.length, 0))
      let expected = case found.kind {
        "mention" -> mention
        _ -> stop
      }
      case bit_array.slice(raw, start, end - start) {
        Ok(actual) if actual == expected -> Ok(#(found.kind, start, end))
        _ -> Error(InvalidSpan)
      }
    })
  case addressed {
    [] -> None
    _ ->
      case list.any(addressed, fn(found) { found.0 == "bot_command" }) {
        True -> Some("stop")
        False -> {
          let spans =
            list.sort(addressed, fn(left, right) {
              int.compare(left.1, right.1)
            })
          let #(at, reversed) =
            list.fold(spans, #(0, []), fn(acc, span) {
              let #(at, pieces) = acc
              case span.1 >= at {
                True -> #(span.2, [piece(raw, at, span.1), ..pieces])
                False -> acc
              }
            })
          Some(
            [piece(raw, at, bit_array.byte_size(raw)), ..reversed]
            |> list.reverse
            |> string.concat
            |> clean
            |> string.trim,
          )
        }
      }
  }
}

fn byte_offset(
  raw: BitArray,
  units: Int,
  bytes: Int,
) -> Result(Int, InvalidSpan) {
  case raw, units {
    _, 0 -> Ok(bytes)
    _, units if units < 0 -> Error(InvalidSpan)
    <<point:utf8_codepoint, rest:bits>>, _ -> {
      let width = case string.utf_codepoint_to_int(point) > 0xFFFF {
        True -> 2
        False -> 1
      }
      byte_offset(
        rest,
        units - width,
        bytes + bit_array.byte_size(raw) - bit_array.byte_size(rest),
      )
    }
    _, _ -> Error(InvalidSpan)
  }
}

fn piece(raw: BitArray, start: Int, end: Int) -> String {
  bit_array.slice(raw, start, end - start)
  |> result.try(bit_array.to_string)
  |> result.unwrap("")
}
