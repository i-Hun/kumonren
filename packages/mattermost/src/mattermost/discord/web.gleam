//// The HTTP calls of Discord. No redirect is followed; a reply has a limit of
//// size. A call that Discord did not run, because too many came at once, is
//// made again after the time that it names.

import ffi
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/dynamic/decode.{type Decoder}
import gleam/erlang/process
import gleam/float
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri
import mattermost/discord/text
import mattermost/parts
import mattermost/rest.{type Failure}

/// Where Discord is: the address of the API, how every address of a file
/// begins, and the domain of the Gateway. A token goes nowhere else.
pub type Hosts {
  Hosts(api: String, files: String, gateway: String, secure: Bool)
}

pub const discord =
  Hosts(
    "https://discord.com/api/v10",
    "https://cdn.discordapp.com/",
    "discord.gg",
    True,
  )

/// Where a stand-in of Discord is. Its Gateway may be without TLS.
pub fn stand_in(
  api api: String,
  files files: String,
  gateway gateway: String,
) -> Hosts {
  Hosts(api:, files:, gateway:, secure: False)
}

const timeout_ms = 15_000

/// Longer for a file: it is sent whole.
const upload_timeout_ms = 60_000

/// The frames of the Gateway wait meanwhile.
const press_timeout_ms = 3000

/// How often a call that was one too many is made again, and the longest wait.
const tries = 4

const longest_wait_ms = 10_000

/// What a client of Discord has to say about itself.
pub const user_agent = "DiscordBot (kumonren, 1)"

/// The address of the Gateway for a new session.
pub fn gateway(hosts: Hosts, token: String) -> Result(String, Failure) {
  use body <- result.try(get(hosts, token, "/gateway/bot"))
  use address <- result.try(rest.decoded(
    body,
    decode.at(["url"], decode.string),
  ))
  trusted_gateway(hosts, address)
}

/// An address of the Gateway, checked before the token goes there.
pub fn trusted_gateway(
  hosts: Hosts,
  address: String,
) -> Result(String, Failure) {
  let trusted = case uri.parse(address) {
    Ok(uri.Uri(scheme: Some(scheme), host: Some(host), userinfo: None, ..)) ->
      { scheme == "wss" || { scheme == "ws" && !hosts.secure } }
      && {
        host == hosts.gateway || string.ends_with(host, "." <> hosts.gateway)
      }
    _ -> False
  }
  case trusted {
    True -> Ok(address)
    False -> Error(rest.UnexpectedAddress)
  }
}

/// Writes a text of the bot, in as many messages as it takes, the last one with
/// the buttons, each a label and what a press sends. It mentions nobody and
/// shows no preview of an address.
pub fn send_message(
  hosts: Hosts,
  token: String,
  channel: String,
  message: String,
  buttons: List(#(String, String)),
) -> Result(Nil, Failure) {
  use channel <- result.try(snowflake(channel))
  let messages = parts.with_buttons(text.messages(message), buttons)
  use #(part, buttons) <- list.try_each(messages)
  let shown = list.append(components(buttons), quiet())
  let body = [#("content", json.string(part)), ..shown]
  call(
    hosts,
    token,
    "/channels/" <> channel <> "/messages",
    "application/json",
    bit_array.from_string(json.to_string(json.object(body))),
    timeout_ms,
  )
  |> result.replace(Nil)
}

/// One row of buttons.
fn components(buttons: List(#(String, String))) -> List(#(String, json.Json)) {
  use <- bool.guard(buttons == [], [])
  let row =
    json.array(buttons, fn(button) {
      json.object([
        #("type", json.int(2)),
        #("style", json.int(2)),
        #("label", json.string(button.0)),
        #("custom_id", json.string(button.1)),
      ])
    })
  let rows = [json.object([#("type", json.int(1)), #("components", row)])]
  [#("components", json.preprocessed_array(rows))]
}

/// Tells Discord that a press arrived; after three seconds without it the
/// person reads that it failed. The answer of the bot is a message of its own.
pub fn answer_press(
  hosts: Hosts,
  token: String,
  press: String,
  press_token: String,
) -> Result(Nil, Failure) {
  use press <- result.try(snowflake(press))
  let path =
    "/interactions/"
    <> press
    <> "/"
    <> uri.percent_encode(press_token)
    <> "/callback"
  let body = json.to_string(json.object([#("type", json.int(6))]))
  let body = bit_array.from_string(body)
  call(hosts, token, path, "application/json", body, press_timeout_ms)
  |> result.replace(Nil)
}

/// No mention of anybody, and `SUPPRESS_EMBEDS`: Discord would fetch an address
/// in the text to show what is there.
fn quiet() -> List(#(String, json.Json)) {
  [
    #(
      "allowed_mentions",
      json.object([#("parse", json.array([], json.string))]),
    ),
    #("flags", json.int(4)),
  ]
}

/// Shows a file in the channel.
pub fn send_file(
  hosts: Hosts,
  token: String,
  channel: String,
  name: String,
  content: BitArray,
) -> Result(Nil, Failure) {
  use channel <- result.try(snowflake(channel))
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
    <> "\r\nContent-Disposition: form-data; name=\"payload_json\""
    <> "\r\nContent-Type: application/json\r\n\r\n"
    <> json.to_string(json.object(quiet()))
    <> "\r\n--"
    <> boundary
    <> "\r\nContent-Disposition: form-data; name=\"files[0]\"; filename=\""
    <> name
    <> "\"\r\nContent-Type: application/octet-stream\r\n\r\n"
  let body =
    bit_array.concat([
      bit_array.from_string(head),
      content,
      bit_array.from_string("\r\n--" <> boundary <> "--\r\n"),
    ])
  call(
    hosts,
    token,
    "/channels/" <> channel <> "/messages",
    "multipart/form-data; boundary=" <> boundary,
    body,
    upload_timeout_ms,
  )
  |> result.replace(Nil)
}

/// The content of the file `<channel>/<message>/<file>`; `None` if the bot
/// cannot have it. The message is read for an address that still works.
pub fn file(
  hosts: Hosts,
  token: String,
  id: String,
) -> Result(Option(BitArray), Failure) {
  case string.split(id, "/") {
    [channel, message, file] -> {
      use channel <- result.try(snowflake(channel))
      use message <- result.try(snowflake(message))
      let path = "/channels/" <> channel <> "/messages/" <> message
      let found = get(hosts, token, path)
      // The message was deleted, or the channel closed.
      let gone =
        found == Error(rest.Refused(403)) || found == Error(rest.Refused(404))
      use <- bool.guard(gone, Ok(None))
      use body <- result.try(found)
      download(hosts, body, file)
    }
    _ -> Error(rest.UnexpectedId(id))
  }
}

fn download(
  hosts: Hosts,
  message: BitArray,
  file: String,
) -> Result(Option(BitArray), Failure) {
  let one = {
    use id <- decode.field("id", decode.string)
    use url <- decode.field("url", decode.string)
    decode.success(#(id, url))
  }
  use files <- result.try(rest.decoded(
    message,
    decode.at(["attachments"], decode.list(one)),
  ))
  case list.key_find(files, file) {
    Error(Nil) -> Ok(None)
    Ok(address) -> {
      use address <- result.try(trusted_file(hosts, address))
      // The address is signed; the token of the bot does not go there.
      let reply =
        ffi.http_request(
          method: ffi.HttpGet,
          url: address,
          headers: [#("connection", "close")],
          timeout_ms: upload_timeout_ms,
        )
      case reply {
        Ok(#(403, _, _)) | Ok(#(404, _, _)) -> Ok(None)
        _ -> rest.answer(reply) |> result.map(Some)
      }
    }
  }
}

fn trusted_file(hosts: Hosts, address: String) -> Result(String, Failure) {
  case string.starts_with(address, hosts.files) {
    True -> Ok(address)
    False -> Error(rest.UnexpectedAddress)
  }
}

/// Up to 100 messages of a channel after the one with the id `after`, each with
/// its id, as `decoder` reads them.
pub fn history(
  hosts: Hosts,
  token: String,
  channel: String,
  after: Int,
  decoder: Decoder(a),
) -> Result(List(#(Int, a)), Failure) {
  use channel <- result.try(snowflake(channel))
  let query =
    uri.query_to_string([
      #("after", int.to_string(after)),
      #("limit", "100"),
    ])
  use body <- result.try(get(
    hosts,
    token,
    "/channels/" <> channel <> "/messages?" <> query,
  ))
  let one = {
    use id <- decode.field("id", decode.string)
    use found <- decode.then(decoder)
    decode.success(#(id, found))
  }
  use found <- result.map(rest.decoded(body, decode.list(one)))
  use #(id, one) <- list.filter_map(found)
  case number(id) {
    Ok(id) -> Ok(#(id, one))
    Error(NotNumber) -> Error(Nil)
  }
}

/// An id that is not one of Discord.
pub type NotNumber {
  NotNumber
}

/// The number that an id of Discord is.
pub fn number(id: String) -> Result(Int, NotNumber) {
  let digits = string.to_graphemes(id)
  case list.all(digits, string.contains("0123456789", _)) {
    True -> int.parse(id) |> result.replace_error(NotNumber)
    False -> Error(NotNumber)
  }
}

/// An id that goes into an address.
fn snowflake(id: String) -> Result(String, Failure) {
  case number(id) {
    Ok(_) -> Ok(id)
    Error(NotNumber) -> Error(rest.UnexpectedId(id))
  }
}

fn get(hosts: Hosts, token: String, path: String) -> Result(BitArray, Failure) {
  again(tries, fn() {
    ffi.http_request(
      method: ffi.HttpGet,
      url: hosts.api <> path,
      headers: headers(token),
      timeout_ms:,
    )
  })
}

fn call(
  hosts: Hosts,
  token: String,
  path: String,
  content_type: String,
  body: BitArray,
  timeout: Int,
) -> Result(BitArray, Failure) {
  again(tries, fn() {
    ffi.http_post(
      url: hosts.api <> path,
      headers: headers(token),
      content_type:,
      body:,
      timeout_ms: timeout,
    )
  })
}

/// Status 429 says that nothing was done, so the same call is safe again.
fn again(
  left: Int,
  send: fn() -> Result(ffi.HttpReply, ffi.HttpFailure),
) -> Result(BitArray, Failure) {
  case send() {
    Ok(#(429, _, body)) if left > 1 -> {
      let wait = wait_ms(body)
      case wait > longest_wait_ms {
        True -> Error(rest.Refused(429))
        False -> {
          process.sleep(wait)
          again(left - 1, send)
        }
      }
    }
    reply -> rest.answer(reply)
  }
}

/// `retry_after` is in seconds, with or without a fraction.
fn wait_ms(body: BitArray) -> Int {
  let seconds =
    decode.one_of(decode.float, [decode.map(decode.int, int.to_float)])
  case json.parse_bits(body, decode.at(["retry_after"], seconds)) {
    Ok(found) -> float.round(found *. 1000.0)
    Error(_) -> 1000
  }
}

fn headers(token: String) -> List(#(String, String)) {
  [
    #("authorization", "Bot " <> token),
    #("user-agent", user_agent),
    #("connection", "close"),
  ]
}
