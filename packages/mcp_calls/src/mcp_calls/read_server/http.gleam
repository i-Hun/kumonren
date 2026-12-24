//// The way to a server that is not in the catalog yet.

import ffi
import gleam/bit_array
import gleam/list
import gleam/result
import mcp_calls/ports.{type Ask}

const timeout_ms = 30_000

/// `key` is the header with the key of the server, if it wants one.
pub fn ask(url: String, key: List(#(String, String))) -> Ask {
  fn(headers, body) {
    let headers = [
      #("connection", "close"),
      #("accept", "application/json, text/event-stream"),
      ..headers
    ]
    case
      ffi.http_post(
        url:,
        headers: list.append(key, headers),
        content_type: "application/json",
        body: bit_array.from_string(body),
        timeout_ms:,
      )
    {
      Ok(#(status, headers, body)) ->
        bit_array.to_string(body)
        |> result.map(fn(text) { #(status, headers, text) })
        |> result.replace_error("the answer is not a text")
      Error(ffi.HttpTimeout) -> Error("the server did not answer in time")
      Error(ffi.HttpTls) -> Error("the certificate of the server is not valid")
      Error(ffi.HttpUnreachable) -> Error("no connection to the server")
      Error(ffi.HttpBroken) -> Error("the server did not answer with HTTP")
    }
  }
}
