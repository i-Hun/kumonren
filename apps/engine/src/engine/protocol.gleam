//// The version of what this engine says to the hub. A hub that cannot serve it
//// refuses each request with 503 and does nothing else, so the engine asks
//// again until the hub or the engine is replaced.

import engine/http_reply.{type Reply}
import engine/hub_client.{type Send}
import gleam/option.{type Option, None, Some}
import gleam/string

/// `hub/protocol` says when to raise it.
pub const header = #("x-kumonren-protocol", "1")

fn sentence(outcome: Reply) -> Option(String) {
  case outcome {
    Ok(#(503, body)) ->
      case hub_client.code_of(503, body) {
        "protocol_too_new" ->
          Some("the hub is older than this engine: waiting for its upgrade")
        "protocol_too_old" ->
          Some("this engine is older than the hub supports: upgrade the engine")
        _ -> None
      }
    Ok(_) | Error(_) -> None
  }
}

pub fn refused(outcome: Reply) -> Bool {
  option.is_some(sentence(outcome))
}

/// Logs the refusal of what an engine keeps asking for: work, and the lease of
/// the turn that it has. The repeats of a single request stay silent.
pub fn noticing(send: Send, log: fn(String) -> Nil) -> Send {
  fn(call: hub_client.Call) {
    let outcome = send(call)
    let steady =
      string.ends_with(call.path, "/claim")
      || string.ends_with(call.path, "/renew")
    case steady, sentence(outcome) {
      True, Some(text) -> log(text)
      True, None | False, _ -> Nil
    }
    outcome
  }
}
