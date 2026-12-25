//// The way to agentgateway.

import ffi
import gleam/bit_array
import gleam/result
import mcp_calls/ports.{type Gateway}

/// A reply with any status is a reply: its body says what is wrong.
pub fn http(url: String, timeout_ms: Int) -> Gateway {
  fn(headers, body) {
    case
      ffi.http_post(
        url:,
        headers: [#("connection", "close"), ..headers],
        content_type: "application/json",
        body: bit_array.from_string(body),
        timeout_ms:,
      )
    {
      // An error of the gateway has another status, and says what is wrong.
      Ok(#(_, _, reply)) ->
        bit_array.to_string(reply) |> result.replace_error(ports.ReplyNotText)
      Error(_) -> Error(ports.NoReply)
    }
  }
}
