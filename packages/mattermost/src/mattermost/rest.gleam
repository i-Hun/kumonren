//// The HTTP calls of the REST API v4 of Mattermost, and what they share with
//// those of Slack. A request is sent once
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

/// Why there is no reply that can be used. It never holds the token or a body.
pub type Failure {
  /// Any status that is not 2xx.
  Refused(status: Int)
  /// After a sent post the server may still have done the work.
  NoReply(ffi.HttpFailure)
  ReplyTooLong(bytes: Int)
  UnexpectedReply(json.DecodeError)
  /// One file was uploaded, and the reply names another number of them.
  UnexpectedFiles(count: Int)
  UnexpectedId(id: String)
  /// Slack refused the call with this word.
  Declined(error: String)
  /// Slack named an address of a file that is not one of its own.
  UnexpectedAddress
  /// The database did not give what Slack delivered.
  Unstored
  /// The chat took a message, and the database did not keep it.
  Unkept
  /// The chat took the first requests of a message and not a later one.
  CutShort(Failure)
  /// The chat takes no file from the bot.
  NoFiles
  /// WhatsApp takes nothing more until the account writes.
  OutsideWindow
  /// A file that is larger than the bot takes.
  OverLimit
}

/// Slack's named reason, distinct from an HTTP or transport failure.
pub fn refusal(failure: Failure) -> Option(String) {
  case failure {
    Declined(reason) -> Some(reason)
    Refused(_)
    | NoReply(_)
    | ReplyTooLong(_)
    | UnexpectedReply(_)
    | UnexpectedFiles(_)
    | UnexpectedId(_)
    | UnexpectedAddress
    | Unstored
    | Unkept
    | CutShort(_)
    | NoFiles
    | OutsideWindow
    | OverLimit -> None
  }
}

/// What a failure of request `index` of one message says about the message.
pub fn of_request(sent: Result(a, Failure), index: Int) -> Result(a, Failure) {
  case index {
    0 -> sent
    _ -> result.map_error(sent, CutShort)
  }
}

/// Why, in words for the log.
pub fn failure_to_string(failure: Failure) -> String {
  case failure {
    Refused(status:) -> "status " <> int.to_string(status)
    NoReply(ffi.HttpTimeout) -> "timeout"
    NoReply(ffi.HttpTls) -> "TLS was refused"
    NoReply(ffi.HttpUnreachable) -> "unreachable"
    NoReply(ffi.HttpBroken) -> "broken connection"
    ReplyTooLong(bytes: _) -> "the reply is too long"
    UnexpectedReply(_) -> "an unexpected reply"
    UnexpectedFiles(count: _) -> "an unexpected number of files"
    UnexpectedId(id: _) -> "an id with unexpected characters"
    Declined(error:) -> "refused: " <> error
    UnexpectedAddress -> "an address that is not one of the chat"
    Unstored -> "the database did not answer"
    Unkept -> "the message went and was not stored"
    CutShort(failure) -> "only a part went: " <> failure_to_string(failure)
    NoFiles -> "the chat takes no files from the bot"
    OutsideWindow -> "the account has not written for 24 hours"
    OverLimit -> "the file is too large"
  }
}

/// What the decoder finds in the reply. `url` is the whole address.
pub fn read(
  url: String,
  token: String,
  decoder: Decoder(a),
) -> Result(a, Failure) {
  use body <- result.try(get(url, token) |> answer)
  decoded(body, decoder)
}

/// `None` if the server says that the bot cannot have the file. Asking again
/// would not help.
pub fn get_file(
  url: String,
  token: String,
) -> Result(Option(BitArray), Failure) {
  case get(url, token) {
    Ok(#(403, _, _)) | Ok(#(404, _, _)) -> Ok(None)
    reply -> answer(reply) |> result.map(Some)
  }
}

pub fn get(
  url: String,
  token: String,
) -> Result(ffi.HttpReply, ffi.HttpFailure) {
  ffi.http_request(
    method: ffi.HttpGet,
    url:,
    headers: headers(token),
    timeout_ms:,
  )
}

/// Writes a post with files that were uploaded before. `<channel>:<root>` writes
/// a reply into the thread of that post.
pub fn send(
  base: String,
  token: String,
  channel_id: String,
  message: String,
  files: List(String),
) -> Result(Nil, Failure) {
  let #(channel_id, thread) = case string.split_once(channel_id, ":") {
    Ok(#(channel, root)) -> #(channel, [#("root_id", json.string(root))])
    Error(Nil) -> #(channel_id, [])
  }
  write(base, token, channel_id, message, [
    #("file_ids", json.array(files, json.string)),
    ..thread
  ])
}

/// Writes a post with buttons below its text.
pub fn send_actions(
  base: String,
  token: String,
  channel_id: String,
  message: String,
  actions: List(json.Json),
) -> Result(Nil, Failure) {
  let below = json.object([#("actions", json.preprocessed_array(actions))])
  write(base, token, channel_id, message, [
    #(
      "props",
      json.object([#("attachments", json.preprocessed_array([below]))]),
    ),
  ])
}

fn write(
  base: String,
  token: String,
  channel_id: String,
  message: String,
  more: List(#(String, json.Json)),
) -> Result(Nil, Failure) {
  json.object([
    #("channel_id", json.string(channel_id)),
    #("message", json.string(message)),
    ..more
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
) -> Result(String, Failure) {
  // The address of a thread is for `send`; a file belongs to the channel.
  let channel_id = case string.split_once(channel_id, ":") {
    Ok(#(channel, _)) -> channel
    Error(Nil) -> channel_id
  }
  let query =
    uri.query_to_string([#("channel_id", channel_id), #("filename", name)])
  let url = base <> "/files?" <> query
  use body <- result.try(post(url, token, "application/octet-stream", content))
  let ids = decode.list(decode.at(["id"], decode.string))
  case decoded(body, decode.at(["file_infos"], ids)) {
    Ok([id]) -> Ok(id)
    Ok(ids) -> Error(UnexpectedFiles(count: list.length(ids)))
    Error(failure) -> Error(failure)
  }
}

pub fn post(
  url: String,
  token: String,
  content_type: String,
  body: BitArray,
) -> Result(BitArray, Failure) {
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

pub fn answer(
  reply: Result(ffi.HttpReply, ffi.HttpFailure),
) -> Result(BitArray, Failure) {
  case reply {
    Ok(#(status, _, body)) if status >= 200 && status < 300 ->
      case bit_array.byte_size(body) {
        bytes if bytes > reply_limit -> Error(ReplyTooLong(bytes:))
        _ -> Ok(body)
      }
    Ok(#(status, _, _)) -> Error(Refused(status:))
    Error(failure) -> Error(NoReply(failure))
  }
}

pub fn decoded(body: BitArray, decoder: Decoder(a)) -> Result(a, Failure) {
  json.parse_bits(body, decoder) |> result.map_error(UnexpectedReply)
}

/// An id that goes into an address.
pub fn identifier(id: String) -> Result(String, Failure) {
  let safe =
    string.to_graphemes(id)
    |> list.all(fn(letter) {
      string.contains("abcdefghijklmnopqrstuvwxyz0123456789", letter)
    })
  case safe && id != "" {
    True -> Ok(id)
    False -> Error(UnexpectedId(id:))
  }
}
