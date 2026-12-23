//// The two HTTP calls of the REST API v4 of Mattermost. A request is sent once
//// and no redirect is followed; a reply has a limit of size.

import ffi
import gleam/bit_array
import gleam/int
import gleam/result

const timeout_ms = 15_000

/// Bytes of a reply. A thousand posts of the longest text are less.
const reply_limit = 20_000_000

pub fn get(url: String, token: String) -> Result(String, String) {
  ffi.http_request(
    method: ffi.HttpGet,
    url:,
    headers: headers(token),
    timeout_ms:,
  )
  |> answer
}

pub fn post(
  url: String,
  token: String,
  body: String,
) -> Result(String, String) {
  ffi.http_post(
    url:,
    headers: headers(token),
    content_type: "application/json",
    body: bit_array.from_string(body),
    timeout_ms:,
  )
  |> answer
}

fn headers(token: String) -> List(#(String, String)) {
  [#("authorization", "Bearer " <> token), #("connection", "close")]
}

/// The words of a failure never hold the token or a body.
fn answer(
  reply: Result(ffi.HttpReply, ffi.HttpFailure),
) -> Result(String, String) {
  case reply {
    Ok(#(status, _, body)) if status >= 200 && status < 300 ->
      case bit_array.byte_size(body) <= reply_limit {
        True ->
          bit_array.to_string(body)
          |> result.replace_error("the reply is not text")
        False -> Error("the reply is too long")
      }
    Ok(#(status, _, _)) -> Error("status " <> int.to_string(status))
    Error(ffi.HttpTimeout) -> Error("timeout")
    Error(ffi.HttpTls) -> Error("TLS was refused")
    Error(ffi.HttpUnreachable) -> Error("unreachable")
    Error(ffi.HttpBroken) -> Error("broken connection")
  }
}
