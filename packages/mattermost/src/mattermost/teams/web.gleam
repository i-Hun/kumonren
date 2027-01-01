//// The HTTP calls of Teams: the keys that Microsoft signs with, a token of the
//// application and a message to a chat. A request is sent once and no redirect
//// is followed.

import ffi
import gleam/bit_array
import gleam/bool
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/result
import gleam/string
import gleam/uri
import mattermost/rest.{type Failure}

const timeout_ms = 15_000

/// How long the keys are used before they are asked for again, as Microsoft
/// asks.
const keys_ms = 86_400_000

/// How often at most a token of an unknown key makes the hub ask again.
const keys_again_ms = 300_000

/// A token is replaced this long before its end.
const token_margin_seconds = 300

/// An application of one tenant: its id, its secret and the id of the tenant.
pub type Bot {
  Bot(app_id: String, password: String, tenant: String)
}

/// Where Microsoft is: who gives tokens, and where the keys are named. `secure`
/// takes messages only to an `https` server.
pub type Hosts {
  Hosts(login: String, metadata: String, secure: Bool)
}

pub const teams =
  Hosts(
    login: "https://login.microsoftonline.com",
    metadata: "https://login.botframework.com/v1/.well-known/openidconfiguration",
    secure: True,
  )

pub fn stand_in(url: String) -> Hosts {
  Hosts(login: url, metadata: url <> "/openid", secure: False)
}

/// The set of keys as JSON, from memory while it is fresh. With `again` it is
/// asked for anew, unless that was done a moment ago.
pub fn keys(
  hosts: Hosts,
  again again: Bool,
  now_ms now: Int,
) -> Result(String, Failure) {
  let name = "teams keys " <> hosts.metadata
  case ffi.kept(name, now) {
    Ok(#(found, until)) -> {
      let is_new = now - { until - keys_ms } < keys_again_ms
      case again && !is_new {
        True -> ask_keys(hosts, name, now)
        False -> Ok(found)
      }
    }
    Error(_) -> ask_keys(hosts, name, now)
  }
}

fn ask_keys(hosts: Hosts, name: String, now: Int) -> Result(String, Failure) {
  use metadata <- result.try(get(hosts.metadata))
  use address <- result.try(rest.decoded(
    metadata,
    decode.at(["jwks_uri"], decode.string),
  ))
  use <- bool.guard(!allowed(hosts, address), Error(rest.UnexpectedAddress))
  use body <- result.try(get(address))
  use found <- result.map(
    bit_array.to_string(body) |> result.replace_error(rest.UnexpectedAddress),
  )
  ffi.keep(name, found, now + keys_ms)
  found
}

/// Writes a text of the bot into a conversation, at the server that delivered
/// its messages. A press of a button, a label and a text, is a message of the
/// person with this text.
pub fn send(
  hosts: Hosts,
  bot: Bot,
  service_url service_url: String,
  conversation conversation: String,
  message message: String,
  buttons buttons: List(#(String, String)),
  now_ms now: Int,
) -> Result(Nil, Failure) {
  use <- bool.guard(!allowed(hosts, service_url), Error(rest.UnexpectedAddress))
  use token <- result.try(token(hosts, bot, now))
  let url =
    without_slash(service_url)
    <> "/v3/conversations/"
    <> uri.percent_encode(conversation)
    <> "/activities"
  json.object([
    #("type", json.string("message")),
    #("text", json.string(message)),
    // The only format that Microsoft names as one with blocks of code.
    #("textFormat", json.string("extendedmarkdown")),
    ..card(buttons)
  ])
  |> json.to_string
  |> bit_array.from_string
  |> rest.post(url, token, "application/json", _)
  |> result.replace(Nil)
}

fn card(buttons: List(#(String, String))) -> List(#(String, json.Json)) {
  use <- bool.guard(buttons == [], [])
  let actions =
    json.array(buttons, fn(button) {
      json.object([
        #("type", json.string("messageBack")),
        #("title", json.string(button.0)),
        #("displayText", json.string(button.0)),
        #("text", json.string(button.1)),
      ])
    })
  let card =
    json.object([
      #("contentType", json.string("application/vnd.microsoft.card.hero")),
      #("content", json.object([#("buttons", actions)])),
    ])
  [#("attachments", json.preprocessed_array([card]))]
}

/// A token of the application for the Bot Connector.
fn token(hosts: Hosts, bot: Bot, now: Int) -> Result(String, Failure) {
  let name = "teams token " <> hosts.login <> " " <> bot.app_id
  case ffi.kept(name, now) {
    Ok(#(found, _)) -> Ok(found)
    Error(_) -> {
      let form =
        uri.query_to_string([
          #("grant_type", "client_credentials"),
          #("client_id", bot.app_id),
          #("client_secret", bot.password),
          #("scope", "https://api.botframework.com/.default"),
        ])
      use body <- result.try(
        ffi.http_post(
          url: hosts.login <> "/" <> bot.tenant <> "/oauth2/v2.0/token",
          headers: headers(),
          content_type: "application/x-www-form-urlencoded",
          body: bit_array.from_string(form),
          timeout_ms:,
        )
        |> rest.answer
        // This is about the application, not about the message.
        |> result.map_error(fn(failure) {
          use <- bool.guard(failure != rest.Refused(400), failure)
          rest.Refused(401)
        }),
      )
      let decoder = {
        use token <- decode.field("access_token", decode.string)
        use seconds <- decode.field("expires_in", decode.int)
        decode.success(#(token, seconds))
      }
      use #(found, seconds) <- result.map(rest.decoded(body, decoder))
      let lasts = int.max(0, seconds - token_margin_seconds)
      ffi.keep(name, found, now + lasts * 1000)
      found
    }
  }
}

fn get(url: String) -> Result(BitArray, Failure) {
  ffi.http_request(method: ffi.HttpGet, url:, headers: headers(), timeout_ms:)
  |> rest.answer
}

fn allowed(hosts: Hosts, address: String) -> Bool {
  case hosts.secure {
    True -> string.starts_with(address, "https://")
    False -> True
  }
}

fn headers() -> List(#(String, String)) {
  [#("connection", "close")]
}

fn without_slash(url: String) -> String {
  case string.ends_with(url, "/") {
    True -> without_slash(string.drop_end(url, 1))
    False -> url
  }
}
