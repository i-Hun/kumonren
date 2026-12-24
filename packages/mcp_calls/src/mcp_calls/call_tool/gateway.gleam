//// The way to agentgateway.

import ffi
import gleam/bit_array
import mcp_calls/ports.{type Gateway}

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
      Ok(#(status, _, reply)) if status >= 200 && status < 300 ->
        bit_array.to_string(reply)
      Ok(_) | Error(_) -> Error(Nil)
    }
  }
}
