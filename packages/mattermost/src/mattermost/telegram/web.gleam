//// The HTTP calls of the Bot API of Telegram. The token is part of every
//// address, so no address goes into a failure. A request is sent once and no
//// redirect is followed; a reply has a limit of size.

import ffi
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri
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
    #("allowed_updates", json.array(["message", "edited_message"], json.string)),
  ])
  |> call(api, token, "getUpdates", _, wait_seconds * 1000 + timeout_ms)
}

/// Writes a text of the bot, in as many messages as it takes.
pub fn send_message(
  api: String,
  token: String,
  chat: String,
  message: String,
) -> Result(Nil, Failure) {
  use part <- list.try_each(text.messages(message))
  let entities =
    json.array(part.entities, fn(entity) {
      json.object([
        #("type", json.string(entity.kind)),
        #("offset", json.int(entity.offset)),
        #("length", json.int(entity.length)),
      ])
    })
  json.object([
    #("chat_id", json.string(chat)),
    #("text", json.string(part.text)),
    #("entities", entities),
    // Telegram would fetch an address in the text to show what is there.
    #("link_preview_options", json.object([#("is_disabled", json.bool(True))])),
  ])
  |> call(api, token, "sendMessage", _, timeout_ms)
  |> result.replace(Nil)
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
