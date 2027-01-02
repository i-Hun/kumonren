//// The version of what this launcher says to the hub. A hub that cannot serve
//// it refuses each request with 503 and does nothing else: no operation runs.

import gleam/bit_array
import gleam/result
import gleam/string

/// `hub/protocol` says when to raise it.
pub const header = #("x-kumonren-protocol", "1")

/// Logs a refusal and passes the answer on.
pub fn noticing(
  answer: Result(#(Int, BitArray), failure),
  log: fn(String) -> Nil,
) -> Result(#(Int, BitArray), failure) {
  case answer {
    Ok(#(503, body)) -> {
      let says = string.contains(
        bit_array.to_string(body) |> result.unwrap(""),
        _,
      )
      case says("\"protocol_too_new\""), says("\"protocol_too_old\"") {
        True, _ -> log("the hub is older than this launcher: upgrade the hub")
        _, True ->
          log("this launcher is older than the hub supports: upgrade it")
        False, False -> Nil
      }
    }
    Ok(_) | Error(_) -> Nil
  }
  answer
}
