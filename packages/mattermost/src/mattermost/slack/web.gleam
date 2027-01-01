//// The HTTP calls of the Web API of Slack. A request is sent once and no
//// redirect is followed; a reply has a limit of size.

import gleam/bit_array
import gleam/bool
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None}
import gleam/result
import gleam/string
import gleam/uri
import mattermost/parts
import mattermost/rest.{type Failure}
import mattermost/slack/text

/// Where Slack is: the address of the Web API, and how every address of a file
/// begins. A token goes nowhere else.
pub type Hosts {
  Hosts(api: String, files: String)
}

pub const slack = Hosts("https://slack.com/api", "https://files.slack.com/")

/// The address of a new websocket. `token` is the token of the app.
pub fn open(hosts: Hosts, token: String) -> Result(String, Failure) {
  form(hosts, token, "apps.connections.open", [])
  |> answered(decode.at(["url"], decode.string))
}

/// `open` against another address, for a stand-in of Slack in tests.
pub fn open_at(api: String, token: String) -> Result(String, Failure) {
  open(Hosts(api:, files: api), token)
}

/// `thread` is empty for a message in the channel itself.
fn post_message(
  hosts: Hosts,
  token: String,
  channel: String,
  thread: String,
  message: String,
  buttons: List(#(String, String)),
) -> Result(Nil, Failure) {
  object(hosts, token, "chat.postMessage", thread, [
    #("channel", json.string(channel)),
    #("text", json.string(text.escape(message))),
    // Slack would fetch the addresses in the text to show what is there.
    #("unfurl_links", json.bool(False)),
    #("unfurl_media", json.bool(False)),
    ..actions(buttons)
  ])
  |> answered(decode.success(Nil))
}

/// Buttons below the text, each a label and what a press sends.
fn actions(buttons: List(#(String, String))) -> List(#(String, json.Json)) {
  use <- bool.guard(buttons == [], [])
  let elements =
    list.index_map(buttons, fn(button, index) {
      json.object([
        #("type", json.string("button")),
        #("action_id", json.string("button-" <> int.to_string(index))),
        #(
          "text",
          json.object([
            #("type", json.string("plain_text")),
            #("text", json.string(button.0)),
          ]),
        ),
        #("value", json.string(button.1)),
      ])
    })
  let block =
    json.object([
      #("type", json.string("actions")),
      #("elements", json.preprocessed_array(elements)),
    ])
  let below = json.object([#("blocks", json.preprocessed_array([block]))])
  [#("attachments", json.preprocessed_array([below]))]
}

/// The content of a file; `None` if the bot cannot have it.
pub fn file(
  hosts: Hosts,
  token: String,
  file_id: String,
) -> Result(Option(BitArray), Failure) {
  let url =
    hosts.api <> "/files.info?" <> uri.query_to_string([#("file", file_id)])
  let address = {
    use body <- result.try(rest.get(url, token) |> rest.answer)
    decoded(body, decode.at(["file", "url_private_download"], decode.string))
  }
  // A file that was deleted, or one that the bot was not given.
  let gone =
    list.map(["file_not_found", "file_deleted", "access_denied"], fn(word) {
      Error(rest.Declined(word))
    })
  use <- bool.guard(list.contains(gone, address), Ok(None))
  use address <- result.try(address)
  use address <- result.try(trusted(hosts, address))
  rest.get_file(address, token)
}

/// Posts a text, or the uploaded files with the text beside them, in the
/// channel or the thread that `channel_id` names, `<channel>:<thread>`. The last
/// message of a text has the buttons.
pub fn send(
  hosts: Hosts,
  token: String,
  channel_id: String,
  message: String,
  files: List(String),
  buttons: List(#(String, String)),
) -> Result(Nil, Failure) {
  let #(channel, thread) =
    string.split_once(channel_id, ":") |> result.unwrap(#(channel_id, ""))
  case files {
    [] ->
      parts.with_buttons(text.parts(message), buttons)
      |> list.index_map(fn(one, index) { #(index, one) })
      |> list.try_each(fn(next) {
        let #(index, one) = next
        post_message(hosts, token, channel, thread, one.0, one.1)
        |> rest.of_request(index)
      })
    _ -> share(hosts, token, channel, thread, files, message)
  }
}

/// Uploads a file that no channel shows yet. Gives the id for `share`.
pub fn upload(
  hosts: Hosts,
  token: String,
  name: String,
  content: BitArray,
) -> Result(String, Failure) {
  let length = int.to_string(bit_array.byte_size(content))
  use #(address, id) <- result.try(
    form(hosts, token, "files.getUploadURLExternal", [
      #("filename", name),
      #("length", length),
    ])
    |> answered({
      use address <- decode.field("upload_url", decode.string)
      use id <- decode.field("file_id", decode.string)
      decode.success(#(address, id))
    }),
  )
  use address <- result.try(trusted(hosts, address))
  use _ <- result.map(rest.post(
    address,
    token,
    "application/octet-stream",
    content,
  ))
  id
}

/// Shows uploaded files in a channel.
fn share(
  hosts: Hosts,
  token: String,
  channel: String,
  thread: String,
  ids: List(String),
  comment: String,
) -> Result(Nil, Failure) {
  let comment = case comment {
    "" -> []
    _ -> [#("initial_comment", json.string(text.escape(comment)))]
  }
  object(hosts, token, "files.completeUploadExternal", thread, [
    #("channel_id", json.string(channel)),
    #(
      "files",
      json.array(ids, fn(id) { json.object([#("id", json.string(id))]) }),
    ),
    ..comment
  ])
  |> answered(decode.success(Nil))
}

fn trusted(hosts: Hosts, address: String) -> Result(String, Failure) {
  case string.starts_with(address, hosts.files) {
    True -> Ok(address)
    False -> Error(rest.UnexpectedAddress)
  }
}

fn object(
  hosts: Hosts,
  token: String,
  method: String,
  thread: String,
  fields: List(#(String, json.Json)),
) -> Result(BitArray, Failure) {
  let fields = case thread {
    "" -> fields
    _ -> [#("thread_ts", json.string(thread)), ..fields]
  }
  json.object(fields)
  |> json.to_string
  |> bit_array.from_string
  |> rest.post(
    hosts.api <> "/" <> method,
    token,
    "application/json; charset=utf-8",
    _,
  )
}

fn form(
  hosts: Hosts,
  token: String,
  method: String,
  fields: List(#(String, String)),
) -> Result(BitArray, Failure) {
  uri.query_to_string(fields)
  |> bit_array.from_string
  |> rest.post(
    hosts.api <> "/" <> method,
    token,
    "application/x-www-form-urlencoded",
    _,
  )
}

pub fn read(
  api: String,
  token: String,
  method: String,
  query: List(#(String, String)),
  decoder: Decoder(a),
) -> Result(a, Failure) {
  let suffix = case query {
    [] -> ""
    _ -> "?" <> uri.query_to_string(query)
  }
  rest.get(api <> "/" <> method <> suffix, token)
  |> rest.answer
  |> answered(decoder)
}

fn answered(
  reply: Result(BitArray, Failure),
  decoder: Decoder(a),
) -> Result(a, Failure) {
  use body <- result.try(reply)
  decoded(body, decoder)
}

/// Slack answers 200 also to a call that it refuses, and says so in the reply.
fn decoded(body: BitArray, decoder: Decoder(a)) -> Result(a, Failure) {
  let outcome = {
    use ok <- decode.field("ok", decode.bool)
    use error <- decode.optional_field("error", "", decode.string)
    decode.success(#(ok, error))
  }
  case rest.decoded(body, outcome) {
    Ok(#(True, _)) -> rest.decoded(body, decoder)
    Ok(#(False, error)) -> Error(rest.Declined(error))
    Error(failure) -> Error(failure)
  }
}
