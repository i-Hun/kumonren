//// One POST of JSON to a receiver that the operator set, for the exports of
//// traces and of the action log.

import ffi
import gleam/bit_array
import gleam/dynamic/decode
import gleam/int
import gleam/json

pub type Post =
  fn(String) -> Result(Nil, SendFailure)

pub type SendFailure {
  /// No connection, or nobody knows whether it arrived.
  NoAnswer
  Refused(status: Int)
  /// A successful HTTP response explicitly reported rejected OTLP spans.
  PartialRejection
}

/// One POST request without a redirect or a repeat. Generic receivers need
/// only return a successful status; their response bodies are ignored.
pub fn http(url: String, timeout_ms: Int) -> Post {
  post(url, [], timeout_ms, fn(_) { Ok(Nil) })
}

/// One authenticated OTLP JSON POST. Only a positive rejected span count, not
/// a warning or an unrecognized response body, overrides a successful status.
pub fn otlp_http(
  url: String,
  headers: List(#(String, String)),
  timeout_ms: Int,
) -> Post {
  let decimal = {
    use value <- decode.then(decode.string)
    case int.parse(value) {
      Ok(count) -> decode.success(count)
      Error(Nil) -> decode.failure(0, "decimal span count")
    }
  }
  let rejected =
    decode.at(
      ["partialSuccess", "rejectedSpans"],
      decode.one_of(decimal, [
        decode.int,
      ]),
    )
  use reply <- post(url, headers, timeout_ms)
  case reply {
    <<>> -> Ok(Nil)
    _ ->
      case json.parse_bits(reply, rejected) {
        Ok(count) if count > 0 -> Error(PartialRejection)
        Ok(_) | Error(_) -> Ok(Nil)
      }
  }
}

fn post(
  url: String,
  headers: List(#(String, String)),
  timeout_ms: Int,
  accepted: fn(BitArray) -> Result(Nil, SendFailure),
) -> Post {
  let headers = [#("connection", "close"), ..headers]
  fn(body) {
    case
      ffi.http_post(
        url:,
        headers:,
        content_type: "application/json",
        body: bit_array.from_string(body),
        timeout_ms:,
      )
    {
      Ok(#(status, _, body)) if status >= 200 && status < 300 -> accepted(body)
      Ok(#(status, _, _)) -> Error(Refused(status))
      Error(ffi.HttpTimeout)
      | Error(ffi.HttpTls)
      | Error(ffi.HttpUnreachable)
      | Error(ffi.HttpBroken) -> Error(NoAnswer)
    }
  }
}
