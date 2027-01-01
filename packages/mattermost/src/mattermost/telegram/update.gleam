//// What `getUpdates` of the Bot API answers.

import gleam/dict
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import mattermost/telegram/group

pub type Update {
  Update(id: Int, news: News)
}

pub type News {
  /// A message, or one part of a message with several files. The parts have the
  /// same `post_id`, and `parts` is true.
  Posted(
    post_id: String,
    channel_id: String,
    user_id: String,
    message: String,
    files: List(File),
    parts: Bool,
    written_ms: Int,
  )
  Edited(post_id: String, message: String)
  /// A person pressed a button of the bot. `message` is what it sends.
  Pressed(
    press: String,
    post_id: String,
    channel_id: String,
    user_id: String,
    message: String,
  )
  Shared(group.Chat, Option(group.Message), List(File))
  SharedEdit(group.Chat, group.Message)
  Left(room: String)
  Nothing
}

/// A file of a message.
pub type File {
  File(id: String, name: String, bytes: Int)
}

pub fn read(body: BitArray) -> Result(List(Update), json.DecodeError) {
  json.parse_bits(body, decode.at(["result"], decode.list(update())))
}

/// One that cannot be read is passed over, or it would be asked for again and
/// again.
fn update() -> Decoder(Update) {
  use id <- decode.field("update_id", decode.int)
  use news <- decode.then(
    decode.one_of(under("message", shared()), [
      under("message", posted()),
      under("edited_message", shared_edit()),
      under("edited_message", edited()),
      under("my_chat_member", membership()),
      under("callback_query", pressed()),
      decode.success(Nothing),
    ]),
  )
  decode.success(Update(id:, news:))
}

fn under(name: String, news: Decoder(News)) -> Decoder(News) {
  use found <- decode.field(name, news)
  decode.success(found)
}

fn shared() -> Decoder(News) {
  use chat <- decode.field("chat", group.chat())
  use message <- decode.then(
    decode.one_of(decode.map(group.message(chat), Some), [decode.success(None)]),
  )
  use files <- decode.then(decode.one_of(files(), [decode.success([])]))
  decode.success(Shared(chat, message, files))
}

fn shared_edit() -> Decoder(News) {
  use chat <- decode.field("chat", group.chat())
  use message <- decode.then(group.message(chat))
  decode.success(SharedEdit(chat, message))
}

fn membership() -> Decoder(News) {
  use chat <- decode.field("chat", group.chat())
  use status <- decode.subfield(["new_chat_member", "status"], decode.string)
  decode.success(case status {
    "left" | "kicked" -> Left(chat.id)
    _ -> Shared(chat, None, [])
  })
}

/// Where a message is, `None` outside a private chat with a person.
fn place(
  next: fn(Option(#(String, String, String))) -> Decoder(a),
) -> Decoder(a) {
  use kind <- decode.subfield(["chat", "type"], decode.string)
  use chat <- decode.subfield(["chat", "id"], decode.int)
  use user <- decode.subfield(["from", "id"], decode.int)
  use is_bot <- decode.subfield(["from", "is_bot"], decode.bool)
  use message <- decode.field("message_id", decode.int)
  use group <- decode.optional_field("media_group_id", "", decode.string)
  let chat = int.to_string(chat)
  // A number of a message is unique in its chat only.
  let post = case group {
    "" -> chat <> "-" <> int.to_string(message)
    _ -> chat <> "-g" <> group
  }
  case kind, is_bot {
    "private", False -> next(Some(#(post, chat, int.to_string(user))))
    _, _ -> next(None)
  }
}

/// The text of a message, or what is written under its files.
fn words(next: fn(String) -> Decoder(a)) -> Decoder(a) {
  use text <- decode.optional_field("text", "", decode.string)
  use caption <- decode.optional_field("caption", "", decode.string)
  next(
    storable(case text {
      "" -> caption
      _ -> text
    }),
  )
}

/// PostgreSQL takes no null character, and a message that cannot be kept would
/// hold up every later one.
fn storable(text: String) -> String {
  string.replace(text, "\u{0000}", "")
}

fn posted() -> Decoder(News) {
  use found <- place
  use message <- words
  use files <- decode.then(files())
  use content <- decode.then(content())
  use group <- decode.optional_field("media_group_id", "", decode.string)
  use written <- decode.field("date", decode.int)
  case found {
    // Telegram also reports what nobody wrote, such as a pinned message.
    Some(#(post_id, channel_id, user_id))
      if message != "" || files != [] || content
    ->
      decode.success(Posted(
        post_id:,
        channel_id:,
        user_id:,
        message:,
        files:,
        parts: group != "",
        written_ms: written * 1000,
      ))
    _ -> decode.success(Nothing)
  }
}

fn edited() -> Decoder(News) {
  use found <- place
  use message <- words
  use group <- decode.optional_field("media_group_id", "", decode.string)
  case found {
    // Of several files only one has the text under it.
    Some(#(post_id, _, _)) if group == "" || message != "" ->
      decode.success(Edited(post_id:, message:))
    _ -> decode.success(Nothing)
  }
}

/// The bot shows buttons only in a private chat.
fn pressed() -> Decoder(News) {
  use press <- decode.field("id", decode.string)
  use user <- decode.subfield(["from", "id"], decode.int)
  use kind <- decode.subfield(["message", "chat", "type"], decode.string)
  use chat <- decode.subfield(["message", "chat", "id"], decode.int)
  use message <- decode.field("data", decode.string)
  let chat = int.to_string(chat)
  decode.success(case kind {
    "private" ->
      Pressed(
        press:,
        post_id: chat <> "-press-" <> press,
        channel_id: chat,
        user_id: int.to_string(user),
        message: storable(message),
      )
    _ -> Nothing
  })
}

/// Something that a person sends and that is neither text nor a file.
fn content() -> Decoder(Bool) {
  let kinds = ["sticker", "location", "contact", "poll", "dice", "venue"]
  use found <- decode.then(decode.dict(decode.string, decode.dynamic))
  decode.success(list.any(kinds, dict.has_key(found, _)))
}

/// The files of a message. A picture comes in several sizes, the largest last.
/// An animation is also given as a document.
fn files() -> Decoder(List(File)) {
  use document <- one("document", "file")
  use audio <- one("audio", "audio.mp3")
  use video <- one("video", "video.mp4")
  use voice <- one("voice", "voice.ogg")
  use round <- one("video_note", "video-note.mp4")
  use sizes <- decode.optional_field(
    "photo",
    [],
    decode.list(file("photo.jpg")),
  )
  let photo = case list.last(sizes) {
    Ok(largest) -> [largest]
    Error(Nil) -> []
  }
  decode.success(list.flatten([document, audio, video, voice, round, photo]))
}

fn one(
  name: String,
  called: String,
  next: fn(List(File)) -> Decoder(a),
) -> Decoder(a) {
  decode.optional_field(
    name,
    [],
    decode.map(file(called), fn(found) { [found] }),
    next,
  )
}

fn file(called: String) -> Decoder(File) {
  use id <- decode.field("file_id", decode.string)
  use name <- decode.optional_field("file_name", called, decode.string)
  use bytes <- decode.optional_field("file_size", 0, decode.int)
  decode.success(File(id:, name: storable(name), bytes:))
}
