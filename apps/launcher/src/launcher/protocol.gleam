//// The version of what this launcher says to the hub. A hub that cannot serve
//// it refuses each request with 503 and does nothing else: no operation runs.

import gleam/dynamic/decode
import gleam/erlang/process
import gleam/json
import gleam/option.{type Option, None, Some}

/// `hub/protocol` says when to raise it.
pub const header = #("x-kumonren-protocol", "1")

fn refusal(answer: Result(#(Int, BitArray), failure)) -> Option(String) {
  case answer {
    Ok(#(503, body)) ->
      case json.parse_bits(body, decode.at(["error"], decode.string)) {
        Ok("protocol_too_new") ->
          Some("the hub is older than this launcher: upgrade the hub")
        Ok("protocol_too_old") ->
          Some("this launcher is older than the hub supports: upgrade it")
        Ok(_) | Error(_) -> None
      }
    Ok(_) | Error(_) -> None
  }
}

/// A preflight can reach another hub during an upgrade. Never repeat an
/// ambiguous answer, even after an earlier, definite version refusal.
pub fn preflight(
  send: fn() -> Result(#(Int, BitArray), failure),
  log: fn(String) -> Nil,
) -> Result(#(Int, BitArray), failure) {
  retry(send, log, 2)
}

fn retry(
  send: fn() -> Result(#(Int, BitArray), failure),
  log: fn(String) -> Nil,
  retries: Int,
) -> Result(#(Int, BitArray), failure) {
  let answer = send()
  case refusal(answer) {
    None -> answer
    Some(text) -> {
      log(text)
      case retries > 0 {
        True -> {
          process.sleep(100)
          retry(send, log, retries - 1)
        }
        False -> answer
      }
    }
  }
}

/// Logs a refusal and passes the answer on.
pub fn noticing(
  answer: Result(#(Int, BitArray), failure),
  log: fn(String) -> Nil,
) -> Result(#(Int, BitArray), failure) {
  case refusal(answer) {
    Some(text) -> log(text)
    None -> Nil
  }
  answer
}
