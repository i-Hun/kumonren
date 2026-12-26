//// A provider over HTTP: its token endpoint (RFC 6749), and what it says about
//// itself.

import ffi
import gleam/bit_array
import gleam/bool
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri
import mcp_hub/ports

/// Shorter than the time for which a key waits for its next one.
const timeout_ms = 10_000

/// Bytes of an answer.
const reply_limit = 100_000

/// Sends a form once and gives the body of a success. No failure holds a token.
pub fn ask(
  url: String,
  fields: List(#(String, String)),
) -> Result(String, ports.ProviderError) {
  let reply =
    ffi.http_post(
      url:,
      headers: [#("accept", "application/json"), #("connection", "close")],
      content_type: "application/x-www-form-urlencoded",
      body: <<uri.query_to_string(fields):utf8>>,
      timeout_ms:,
    )
  case reply {
    Ok(#(status, _, body)) -> read(status, body)
    Error(ffi.HttpTls) -> Error(ports.ProviderBroken("TLS was refused"))
    Error(ffi.HttpTimeout)
    | Error(ffi.HttpUnreachable)
    | Error(ffi.HttpBroken) -> Error(ports.ProviderSilent)
  }
}

/// `ports.Web` over HTTP.
pub fn web(
  url: String,
  body: Option(String),
) -> Result(#(Int, List(#(String, String)), BitArray), ports.ProviderError) {
  let headers = [
    #("accept", "application/json, text/event-stream"),
    #("connection", "close"),
  ]
  let reply = case body {
    None -> ffi.http_request(ffi.HttpGet, url:, headers:, timeout_ms:)
    Some(body) ->
      ffi.http_post(
        url:,
        headers:,
        content_type: "application/json",
        body: <<body:utf8>>,
        timeout_ms:,
      )
  }
  case reply {
    Ok(#(status, headers, body)) ->
      case bit_array.byte_size(body) > reply_limit {
        True -> Error(ports.ProviderBroken("a long answer"))
        False -> Ok(#(status, headers, body))
      }
    Error(ffi.HttpTls) -> Error(ports.ProviderBroken("TLS was refused"))
    Error(ffi.HttpTimeout)
    | Error(ffi.HttpUnreachable)
    | Error(ffi.HttpBroken) -> Error(ports.ProviderSilent)
  }
}

pub fn read(
  status: Int,
  body: BitArray,
) -> Result(String, ports.ProviderError) {
  use <- bool.guard(
    bit_array.byte_size(body) > reply_limit,
    Error(ports.ProviderBroken("a long answer")),
  )
  case status {
    // Some providers report a refusal as a success.
    200 ->
      case is_refusal(body) {
        True -> Error(refused(status, body))
        False ->
          bit_array.to_string(body)
          |> result.replace_error(ports.ProviderBroken("no text"))
      }
    408 | 429 -> Error(ports.ProviderSilent)
    _ if status >= 500 -> Error(ports.ProviderSilent)
    _ -> Error(refused(status, body))
  }
}

/// An error and no token.
fn is_refusal(body: BitArray) -> Bool {
  let has = fn(field) {
    json.parse_bits(body, decode.at([field], decode.string)) |> result.is_ok
  }
  has("error") && !has("access_token")
}

/// `invalid_grant` is about the code or the refresh token. Some providers have a
/// word of their own for a refresh token that has ended. Any other word is about
/// our client.
fn refused(status: Int, body: BitArray) -> ports.ProviderError {
  let code =
    json.parse_bits(body, decode.at(["error"], decode.string))
    |> result.unwrap("")
  case code {
    "invalid_grant" | "bad_refresh_token" | "invalid_refresh_token" ->
      ports.GrantOver
    _ -> ports.ProviderBroken("status " <> int.to_string(status) <> word(code))
  }
}

/// A code is a word; anything else could be a part of what we sent.
fn word(code: String) -> String {
  let letters = "abcdefghijklmnopqrstuvwxyz_"
  let plain =
    code != ""
    && string.length(code) <= 40
    && list.all(string.to_graphemes(code), string.contains(letters, _))
  case plain {
    True -> " " <> code
    False -> ""
  }
}
