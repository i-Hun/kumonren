//// What Meta posts to the webhook of the Cloud API. Only messages that one
//// account writes to the number of the bot are taken: never those of a group or
//// of another number of the same app.

import gleam/bit_array
import gleam/crypto
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json
import gleam/list
import gleam/result
import gleam/string

pub type News {
  /// `account` is the id of the writer for this business, or their number.
  /// `message` is empty for what is neither text nor a file.
  Written(
    post_id: String,
    account: String,
    phone: String,
    message: String,
    files: List(File),
    written_ms: Int,
  )
  /// The button of a template: it only lets the bot write again.
  Tapped(account: String, phone: String, written_ms: Int)
  /// A message of the bot that WhatsApp did not deliver.
  Failed(account: String, phone: String, code: Int)
  Nothing
}

/// A file of a message. WhatsApp does not say its size here.
pub type File {
  File(id: String, name: String)
}

/// What the body says of the number `phone_id`. An item that cannot be read is
/// passed over, or Meta would send it for days.
pub fn read(
  body: BitArray,
  phone_id: String,
) -> Result(List(News), json.DecodeError) {
  let change = {
    use number <- decode.then(decode.optionally_at(
      ["value", "metadata", "phone_number_id"],
      "",
      decode.string,
    ))
    use messages <- decode.then(items("messages", message()))
    use statuses <- decode.then(items("statuses", status()))
    decode.success(case number == phone_id {
      True -> list.append(messages, statuses)
      False -> []
    })
  }
  let entry = decode.at(["changes"], decode.list(change))
  json.parse_bits(body, decode.at(["entry"], decode.list(entry)))
  |> result.map(fn(entries) { entries |> list.flatten |> list.flatten })
}

fn items(name: String, item: Decoder(News)) -> Decoder(List(News)) {
  decode.optionally_at(
    ["value", name],
    [],
    decode.list(decode.one_of(item, [decode.success(Nothing)])),
  )
}

fn status() -> Decoder(News) {
  use state <- decode.field("status", decode.string)
  use account <- text_field("recipient_user_id")
  use phone <- text_field("recipient_id")
  use codes <- decode.optional_field(
    "errors",
    [],
    decode.list(decode.at(["code"], decode.int)),
  )
  decode.success(case state, codes {
    "failed", [code, ..] -> Failed(account:, phone:, code:)
    "failed", [] -> Failed(account:, phone:, code: 0)
    _, _ -> Nothing
  })
}

fn text_field(name: String, next: fn(String) -> Decoder(a)) -> Decoder(a) {
  decode.optional_field(name, "", decode.string, next)
}

fn message() -> Decoder(News) {
  use wamid <- decode.field("id", decode.string)
  // An id of WhatsApp is long and holds signs that a key of a request may not,
  // so a part of its digest stands for it.
  let digest = crypto.hash(crypto.Sha256, <<wamid:utf8>>)
  let post_id =
    "wa-"
    <> string.lowercase(bit_array.base16_encode(digest))
    |> string.slice(0, 51)
  use user <- text_field("from_user_id")
  use phone <- text_field("from")
  use group <- text_field("group_id")
  use kind <- decode.field("type", decode.string)
  use time <- decode.field("timestamp", decode.string)
  let account = case user {
    "" -> phone
    _ -> user
  }
  case int.parse(time), account, group {
    Ok(seconds), account, "" if account != "" -> {
      let written_ms = seconds * 1000
      let written = fn(message, files) {
        Written(post_id:, account:, phone:, message:, files:, written_ms:)
      }
      case kind {
        "text" ->
          decode.at(["text", "body"], decode.string)
          |> decode.map(fn(body) { written(storable(body), []) })
        "image" | "document" | "audio" | "video" | "sticker" ->
          decode.at([kind], file(kind))
          |> decode.map(fn(found) { written(found.1, [found.0]) })
        // A button of the bot. A press is the message that it sends.
        "interactive" ->
          decode.at(["interactive", "button_reply", "id"], decode.string)
          |> decode.map(fn(value) { written(storable(value), []) })
        "button" -> decode.success(Tapped(account:, phone:, written_ms:))
        // Nobody wrote these.
        "reaction" | "system" -> decode.success(Nothing)
        _ -> decode.success(written("", []))
      }
    }
    _, _, _ -> decode.success(Nothing)
  }
}

/// A file and what is written under it.
fn file(kind: String) -> Decoder(#(File, String)) {
  use id <- decode.field("id", decode.string)
  use mime <- text_field("mime_type")
  use name <- text_field("filename")
  use caption <- text_field("caption")
  let name = case name {
    "" -> kind <> extension(mime)
    _ -> name
  }
  decode.success(#(File(id:, name: storable(name)), storable(caption)))
}

/// For a file without a name: `.ogg` of `audio/ogg; codecs=opus`.
fn extension(mime: String) -> String {
  let kind = case string.split_once(mime, ";") {
    Ok(#(kind, _)) -> kind
    Error(Nil) -> mime
  }
  case kind {
    "image/jpeg" -> ".jpg"
    "image/png" -> ".png"
    "image/webp" -> ".webp"
    "audio/ogg" -> ".ogg"
    "audio/mpeg" -> ".mp3"
    "audio/mp4" -> ".m4a"
    "audio/aac" -> ".aac"
    "audio/amr" -> ".amr"
    "video/mp4" -> ".mp4"
    "video/3gpp" -> ".3gp"
    _ -> ""
  }
}

/// PostgreSQL takes no null character, and a message that cannot be kept would
/// hold up every later one.
fn storable(text: String) -> String {
  string.replace(text, "\u{0000}", "")
}
