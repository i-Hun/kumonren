//// The two HTTP calls of the REST API v4 of Mattermost. A request is sent once
//// and no redirect is followed; a reply has a limit of size.

import ffi
import gleam/bit_array
import gleam/result

const timeout_ms = 15_000

/// Bytes of a reply. A thousand posts of the longest text are less.
const reply_limit = 20_000_000

/// Why there is no reply. `Refused` is any status that is not 2xx.
pub type Failure {
  Refused(status: Int)
  NoReply(ffi.HttpFailure)
  TooLong(bytes: Int)
  NotText
}

/// The body of the reply. `url` is the whole address.
pub fn get(url: String, token: String) -> Result(String, Failure) {
  ffi.http_request(
    method: ffi.HttpGet,
    url:,
    headers: headers(token),
    timeout_ms:,
  )
  |> answer
}

/// The body of the reply. After `NoReply` the server may still have done the
/// work.
pub fn post(
  url: String,
  token: String,
  body: String,
) -> Result(String, Failure) {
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

/// A failure never holds the token or a body.
fn answer(
  reply: Result(ffi.HttpReply, ffi.HttpFailure),
) -> Result(String, Failure) {
  case reply {
    Ok(#(status, _, body)) if status >= 200 && status < 300 ->
      case bit_array.byte_size(body) {
        bytes if bytes > reply_limit -> Error(TooLong(bytes:))
        _ -> bit_array.to_string(body) |> result.replace_error(NotText)
      }
    Ok(#(status, _, _)) -> Error(Refused(status:))
    Error(failure) -> Error(NoReply(failure))
  }
}
