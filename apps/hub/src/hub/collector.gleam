//// One POST of JSON to a receiver that the operator set, for the exports of
//// traces and of the action log.

import ffi
import gleam/bit_array

pub type Post =
  fn(String) -> Result(Nil, SendFailure)

pub type SendFailure {
  /// No connection, or nobody knows whether it arrived.
  NoAnswer
  Refused(status: Int)
}

/// One POST request without a redirect or a repeat.
pub fn http(url: String, timeout_ms: Int) -> Post {
  fn(body) {
    case
      ffi.http_post(
        url:,
        headers: [#("connection", "close")],
        content_type: "application/json",
        body: bit_array.from_string(body),
        timeout_ms:,
      )
    {
      Ok(#(status, _, _)) if status >= 200 && status < 300 -> Ok(Nil)
      Ok(#(status, _, _)) -> Error(Refused(status))
      Error(ffi.HttpTimeout)
      | Error(ffi.HttpTls)
      | Error(ffi.HttpUnreachable)
      | Error(ffi.HttpBroken) -> Error(NoAnswer)
    }
  }
}
