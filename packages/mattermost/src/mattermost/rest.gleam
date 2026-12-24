//// The HTTP calls of the REST API v4 of Mattermost. A request is sent once
//// and no redirect is followed; a reply has a limit of size.

import ffi
import gleam/bit_array
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri

const timeout_ms = 15_000

/// Bytes of a reply. A thousand posts of the longest text are less.
const reply_limit = 20_000_000

pub fn read(
  url: String,
  token: String,
  decoder: Decoder(a),
) -> Result(a, String) {
  use body <- result.try(get(url, token) |> answer)
  decoded(body, decoder)
}

/// `None` if the server says that the bot cannot have the file. Asking again
/// would not help.
pub fn get_file(
  url: String,
  token: String,
) -> Result(Option(BitArray), String) {
  case get(url, token) {
    Ok(#(403, _, _)) | Ok(#(404, _, _)) -> Ok(None)
    reply -> answer(reply) |> result.map(Some)
  }
}

fn get(url: String, token: String) -> Result(ffi.HttpReply, ffi.HttpFailure) {
  ffi.http_request(
    method: ffi.HttpGet,
    url:,
    headers: headers(token),
    timeout_ms:,
  )
}

/// Writes a post with files that were uploaded before.
pub fn send(
  base: String,
  token: String,
  channel_id: String,
  message: String,
  files: List(String),
) -> Result(Nil, String) {
  json.object([
    #("channel_id", json.string(channel_id)),
    #("message", json.string(message)),
    #("file_ids", json.array(files, json.string)),
  ])
  |> json.to_string
  |> bit_array.from_string
  |> post(base <> "/posts", token, "application/json", _)
  |> result.replace(Nil)
}

/// Uploads a file for a post of the channel. Gives the id for `send`.
pub fn upload(
  base: String,
  token: String,
  channel_id: String,
  name: String,
  content: BitArray,
) -> Result(String, String) {
  let query =
    uri.query_to_string([#("channel_id", channel_id), #("filename", name)])
  let url = base <> "/files?" <> query
  use body <- result.try(post(url, token, "application/octet-stream", content))
  let ids = decode.list(decode.at(["id"], decode.string))
  case decoded(body, decode.at(["file_infos"], ids)) {
    Ok([id]) -> Ok(id)
    Ok(_) -> Error("an unexpected number of files")
    Error(detail) -> Error(detail)
  }
}

fn post(
  url: String,
  token: String,
  content_type: String,
  body: BitArray,
) -> Result(BitArray, String) {
  ffi.http_post(
    url:,
    headers: headers(token),
    content_type:,
    body:,
    timeout_ms:,
  )
  |> answer
}

fn headers(token: String) -> List(#(String, String)) {
  [#("authorization", "Bearer " <> token), #("connection", "close")]
}

/// The words of a failure never hold the token or a body.
fn answer(
  reply: Result(ffi.HttpReply, ffi.HttpFailure),
) -> Result(BitArray, String) {
  case reply {
    Ok(#(status, _, body)) if status >= 200 && status < 300 ->
      case bit_array.byte_size(body) <= reply_limit {
        True -> Ok(body)
        False -> Error("the reply is too long")
      }
    Ok(#(status, _, _)) -> Error("status " <> int.to_string(status))
    Error(ffi.HttpTimeout) -> Error("timeout")
    Error(ffi.HttpTls) -> Error("TLS was refused")
    Error(ffi.HttpUnreachable) -> Error("unreachable")
    Error(ffi.HttpBroken) -> Error("broken connection")
  }
}

fn decoded(body: BitArray, decoder: Decoder(a)) -> Result(a, String) {
  json.parse_bits(body, decoder)
  |> result.replace_error("an unexpected reply")
}

/// An id that goes into an address.
pub fn identifier(id: String) -> Result(String, String) {
  let safe =
    string.to_graphemes(id)
    |> list.all(fn(letter) {
      string.contains("abcdefghijklmnopqrstuvwxyz0123456789", letter)
    })
  case safe && id != "" {
    True -> Ok(id)
    False -> Error("an id with unexpected characters")
  }
}
