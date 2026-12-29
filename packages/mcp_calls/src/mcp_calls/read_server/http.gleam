//// The way to a server that is not in the catalog yet.

import ffi
import gleam/bit_array
import gleam/list
import gleam/result
import mcp_calls/ports.{type Ask}

const timeout_ms = 30_000

/// `key` is the header with the key of the server, if it wants one.
pub fn ask(
  url: String,
  key: List(#(String, String)),
  authorities: ffi.Authorities,
) -> Ask {
  fn(headers, body) {
    let headers = [
      #("connection", "close"),
      #("accept", "application/json, text/event-stream"),
      ..headers
    ]
    case
      ffi.http_trusting(
        authorities,
        ffi.HttpPost("application/json", bit_array.from_string(body)),
        url,
        list.append(key, headers),
        timeout_ms,
      )
    {
      Ok(#(status, headers, body)) ->
        bit_array.to_string(body)
        |> result.map(fn(text) { #(status, headers, text) })
        |> result.replace_error(ports.AnswerNotText)
      Error(ffi.HttpTimeout) -> Error(ports.TimedOut)
      Error(ffi.HttpTls) -> Error(ports.CertificateRefused)
      Error(ffi.HttpUnreachable) -> Error(ports.Unreachable)
      Error(ffi.HttpBroken) -> Error(ports.NotHttp)
    }
  }
}
