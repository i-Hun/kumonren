//// Brings one message to a program: one POST, without a redirect or a repeat.

import ffi
import gleam/bit_array
import gleam/int
import webhooks.{type Request}

/// The program has the message after a 2xx status. Its reply is not kept.
pub fn send(request: Request) -> Result(Nil, String) {
  let webhooks.Request(url:, headers:, body:) = request
  case
    ffi.http_post(
      url:,
      headers: [#("connection", "close"), ..headers],
      content_type: "application/json",
      body: bit_array.from_string(body),
      timeout_ms: webhooks.timeout_ms,
    )
  {
    Ok(#(status, _, _)) if status >= 200 && status < 300 -> Ok(Nil)
    Ok(#(status, _, _)) -> Error("HTTP " <> int.to_string(status))
    Error(ffi.HttpTimeout) -> Error("no answer in time")
    Error(ffi.HttpTls) -> Error("the certificate was refused")
    Error(ffi.HttpUnreachable) -> Error("no connection")
    Error(ffi.HttpBroken) -> Error("the connection broke")
  }
}
