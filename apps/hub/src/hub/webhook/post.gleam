//// Brings one message to a program: one POST, without a redirect or a repeat.

import ffi
import gleam/bit_array
import webhooks.{type Request, type SendError}

/// The program has the message after a 2xx status. Its reply is not kept.
pub fn send(request: Request) -> Result(Nil, SendError) {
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
    Ok(#(status, _, _)) -> Error(webhooks.other_status(status))
    Error(ffi.HttpTimeout) -> Error(webhooks.no_answer)
    Error(ffi.HttpTls) -> Error(webhooks.certificate_refused)
    Error(ffi.HttpUnreachable) -> Error(webhooks.no_connection)
    Error(ffi.HttpBroken) -> Error(webhooks.connection_broke)
  }
}
