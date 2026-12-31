//// The HTTP calls of the Bot API of Telegram. The token is part of every
//// address, so no address goes into a failure. A request is sent once and no
//// redirect is followed; a reply has a limit of size.

import ffi
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri
import mattermost/parts
import mattermost/rest.{type Failure}
import mattermost/telegram/text

pub const api = "https://api.telegram.org"

const timeout_ms = 15_000

/// Longer for a file: it is sent whole.
const upload_timeout_ms = 60_000

/// The reply of `getUpdates`.
pub fn get_updates(
  api: String,
  token: String,
  offset: Int,
  wait_seconds: Int,
) -> Result(BitArray, Failure) {
  json.object([
    #("offset", json.int(offset)),
    #("timeout", json.int(wait_seconds)),
    #(
      "allowed_updates",
      json.array(
        ["message", "edited_message", "my_chat_member", "callback_query"],
        json.string,
      ),
    ),
  ])
  |> call(api, token, "getUpdates", _, wait_seconds * 1000 + timeout_ms)
}

pub fn username(api: String, token: String) -> Result(String, Failure) {
  use body <- result.try(call(api, token, "getMe", json.object([]), timeout_ms))
  rest.decoded(body, {
    use ok <- decode.field("ok", decode.bool)
    use name <- decode.subfield(["result", "username"], decode.string)
    case ok && name != "" {
      True -> decode.success(name)
      False -> decode.failure("", "bot username")
    }
  })
}

pub type Destination {
  Direct(chat: String)
  Reply(room: String, topic: String, parent: String)
}

pub type Sent {
  Sent(id: Int, sender: Int, author: String, date: Int)
}

/// Writes a text of the bot, in as many messages as it takes, the last one with
/// the buttons, each a label and what a press sends. Keep the identity of each
/// part as soon as Telegram accepts it.
pub fn send_message(
  api: String,
  token: String,
  recipient: Destination,
  message: String,
  buttons: List(#(String, String)),
  keep: Option(fn(Sent, String) -> Result(Nil, Failure)),
) -> Result(Nil, Failure) {
  use fields <- result.try(destination(recipient))
  let messages =
    parts.with_buttons(text.messages(message), buttons)
    |> list.index_map(fn(one, index) { #(index, one) })
  use #(index, #(part, buttons)) <- list.try_each(messages)
  send_one(api, token, fields, part, buttons, keep)
  |> rest.of_request(index)
}

fn send_one(
  api: String,
  token: String,
  fields: List(#(String, json.Json)),
  part: text.Message,
  buttons: List(#(String, String)),
  keep: Option(fn(Sent, String) -> Result(Nil, Failure)),
) -> Result(Nil, Failure) {
  let fields = list.append(keyboard(buttons), fields)
  let entities =
    json.array(part.entities, fn(entity) {
      json.object([
        #("type", json.string(entity.kind)),
        #("offset", json.int(entity.offset)),
        #("length", json.int(entity.length)),
      ])
    })
  use body <- result.try(
    json.object([
      #("text", json.string(part.text)),
      #("entities", entities),
      // Telegram would fetch an address in the text to show what is there.
      #(
        "link_preview_options",
        json.object([#("is_disabled", json.bool(True))]),
      ),
      ..fields
    ])
    |> call(api, token, "sendMessage", _, timeout_ms),
  )
  case keep {
    None -> Ok(Nil)
    Some(keep) -> {
      use sent <- result.try(rest.decoded(
        body,
        decode.at(["result"], sent_message()),
      ))
      keep(sent, part.text)
    }
  }
}

fn keyboard(buttons: List(#(String, String))) -> List(#(String, json.Json)) {
  use <- bool.guard(buttons == [], [])
  let row =
    json.array(buttons, fn(button) {
      json.object([
        #("text", json.string(button.0)),
        #("callback_data", json.string(button.1)),
      ])
    })
  [
    #(
      "reply_markup",
      json.object([#("inline_keyboard", json.preprocessed_array([row]))]),
    ),
  ]
}

/// Tells Telegram that a press arrived. The button shows a clock until then.
pub fn answer_press(
  api: String,
  token: String,
  press: String,
) -> Result(Nil, Failure) {
  json.object([#("callback_query_id", json.string(press))])
  |> call(api, token, "answerCallbackQuery", _, timeout_ms)
  |> result.replace(Nil)
}

fn sent_message() -> decode.Decoder(Sent) {
  use id <- decode.field("message_id", decode.int)
  use sender <- decode.subfield(["from", "id"], decode.int)
  use author <- decode.subfield(["from", "first_name"], decode.string)
  use date <- decode.field("date", decode.int)
  decode.success(Sent(id:, sender:, author:, date:))
}

fn destination(
  recipient: Destination,
) -> Result(List(#(String, json.Json)), Failure) {
  case recipient {
    Reply(room:, topic:, parent:) -> {
      use id <- result.try(
        int.parse(parent) |> result.replace_error(rest.UnexpectedAddress),
      )
      let fields = [
        #("chat_id", json.string(room)),
        #("reply_parameters", json.object([#("message_id", json.int(id))])),
      ]
      case topic {
        "" -> Ok(fields)
        _ -> {
          use id <- result.map(
            int.parse(topic) |> result.replace_error(rest.UnexpectedAddress),
          )
          [#("message_thread_id", json.int(id)), ..fields]
        }
      }
    }
    Direct(chat) -> Ok([#("chat_id", json.string(chat))])
  }
}

/// Shows a file in the chat.
pub fn send_document(
  api: String,
  token: String,
  chat: String,
  name: String,
  content: BitArray,
) -> Result(Nil, Failure) {
  let boundary =
    "kumonren-" <> bit_array.base16_encode(crypto.strong_random_bytes(16))
  // The name stands in a quoted header.
  let name =
    list.fold(["\"", "\\", "\r", "\n"], name, fn(name, letter) {
      string.replace(name, letter, "_")
    })
  let head =
    "--"
    <> boundary
    <> "\r\nContent-Disposition: form-data; name=\"chat_id\"\r\n\r\n"
    <> chat
    <> "\r\n--"
    <> boundary
    <> "\r\nContent-Disposition: form-data; name=\"document\"; filename=\""
    <> name
    <> "\"\r\nContent-Type: application/octet-stream\r\n\r\n"
  let body =
    bit_array.concat([
      bit_array.from_string(head),
      content,
      bit_array.from_string("\r\n--" <> boundary <> "--\r\n"),
    ])
  post(
    address(api, token, "sendDocument"),
    "multipart/form-data; boundary=" <> boundary,
    body,
    upload_timeout_ms,
  )
  |> result.replace(Nil)
}

/// The content of a file; `None` if the bot cannot have it.
pub fn file(
  api: String,
  token: String,
  file_id: String,
) -> Result(Option(BitArray), Failure) {
  let found =
    json.object([#("file_id", json.string(file_id))])
    |> call(api, token, "getFile", _, timeout_ms)
  // A file over 20 MB, or one that is gone.
  use <- bool.guard(found == Error(rest.Refused(400)), Ok(None))
  use body <- result.try(found)
  use path <- result.try(rest.decoded(
    body,
    decode.at(["result", "file_path"], decode.string),
  ))
  let segments = string.split(path, "/")
  use <- bool.guard(
    list.any(segments, fn(part) { part == ".." || part == "." || part == "" }),
    Error(rest.UnexpectedAddress),
  )
  let path = list.map(segments, uri.percent_encode) |> string.join("/")
  let reply =
    ffi.http_request(
      method: ffi.HttpGet,
      url: api <> "/file/bot" <> token <> "/" <> path,
      headers: headers(),
      timeout_ms: upload_timeout_ms,
    )
  case reply {
    Ok(#(404, _, _)) -> Ok(None)
    _ -> rest.answer(reply) |> result.map(Some)
  }
}

fn address(api: String, token: String, method: String) -> String {
  api <> "/bot" <> token <> "/" <> method
}

fn call(
  api: String,
  token: String,
  method: String,
  body: json.Json,
  timeout: Int,
) -> Result(BitArray, Failure) {
  post(
    address(api, token, method),
    "application/json",
    bit_array.from_string(json.to_string(body)),
    timeout,
  )
}

fn post(
  url: String,
  content_type: String,
  body: BitArray,
  timeout: Int,
) -> Result(BitArray, Failure) {
  ffi.http_post(
    url:,
    headers: headers(),
    content_type:,
    body:,
    timeout_ms: timeout,
  )
  |> rest.answer
}

fn headers() -> List(#(String, String)) {
  [#("connection", "close")]
}
