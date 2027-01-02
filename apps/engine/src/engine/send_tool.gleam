//// The hub route for individual tool dispatches and approval readback.

import agent_loop.{type ToolCall}
import engine/http_reply.{type Reply}
import engine/hub_client.{type Send, type Turn}
import engine/hub_repeat
import engine/protocol
import engine/tools
import gleam/dynamic/decode.{type Decoder}
import gleam/json
import gleam/option.{None, Some}
import gleam/string

pub const unknown_text =
  "outcome unknown: the hub did not answer, so it may or may not have been done. Check what happened before you make a new call"

pub type Answer {
  /// The call needs a person, or a plan looks again later.
  Waiting
  /// The calls of a list may be made now, those of a plan one after another.
  Ready(plan: Bool)
  Done(content: String)
  Showed(content: String, image: String)
  /// A refusal, or nobody can tell whether the call reached the receiver.
  Failed(message: String)
}

fn answer() -> Decoder(Answer) {
  use state <- decode.field("state", decode.string)
  answer_in_state(state)
}

fn answer_in_state(state: String) -> Decoder(Answer) {
  case state {
    "waiting" -> decode.success(Waiting)
    "ready" -> {
      use content <- decode.field("content", decode.string)
      decode.success(Ready(plan: content == "in_order"))
    }
    _ -> completed(state)
  }
}

fn completed(state: String) -> Decoder(Answer) {
  use content <- decode.field("content", decode.string)
  use image <- decode.optional_field(
    "image",
    None,
    decode.map(decode.string, Some),
  )
  decode.success(case state, image {
    "unknown", _ -> Failed(content)
    _, Some(image) -> Showed(content, image)
    _, None -> Done(content)
  })
}

/// A script only sends individual calls. A plan status or an unrecognized
/// response is not an answer and cannot let the program make another call.
fn script_answer() -> Decoder(Answer) {
  use state <- decode.field("state", decode.string)
  case state {
    "waiting" -> {
      use content <- decode.optional_field(
        "content",
        None,
        decode.optional(decode.string),
      )
      use image <- decode.optional_field(
        "image",
        None,
        decode.optional(decode.string),
      )
      case content, image {
        None, None -> decode.success(Waiting)
        _, _ ->
          decode.failure(
            Failed(unknown_text),
            "an approval wait without a result",
          )
      }
    }
    "done" -> completed(state)
    "unknown" -> {
      use content <- decode.field("content", decode.string)
      decode.success(Failed("the hub reported uncertainty: " <> content))
    }
    _ -> decode.failure(Failed(unknown_text), "the state of one tool call")
  }
}

/// With `whole`, the answer goes to a file instead of the model.
pub fn request(
  send: Send,
  turn: Turn,
  call: ToolCall,
  whole whole: Bool,
) -> Answer {
  request_with(send, turn, call, whole, answer(), fn(reply) { reply }, Failed)
}

/// Only the model's individual MCP call can carry a transient explanation.
pub fn model_request(
  send: Send,
  turn: Turn,
  call: ToolCall,
) -> #(Answer, option.Option(String)) {
  let decoder = case call.name {
    "call_tool" -> {
      use state <- decode.field("state", decode.string)
      use reply <- decode.then(answer_in_state(state))
      case reply {
        Done(_) if state == "done" -> {
          use diagnostic <- decode.optional_field(
            "diagnostic",
            None,
            decode.map(decode.string, Some),
          )
          decode.success(#(reply, diagnostic))
        }
        Waiting | Ready(_) | Done(_) | Showed(..) | Failed(_) ->
          decode.success(#(reply, None))
      }
    }
    _ -> baseline(answer())
  }
  request_with(send, turn, call, False, decoder, fn(reply) { reply }, fn(text) {
    #(Failed(text), None)
  })
}

fn baseline(
  decoder: Decoder(Answer),
) -> Decoder(#(Answer, option.Option(String))) {
  decode.map(decoder, fn(answer) { #(answer, None) })
}

/// A call of a program, repeated like one of the model: the hub keeps a record
/// for each call ID and never sends the call twice. The answer stays whole.
pub fn script_request(send: Send, turn: Turn, call: ToolCall) -> Answer {
  let judged = fn(reply) {
    case reply {
      Ok(#(status, _)) if status >= 500 && status != 502 && status != 503 ->
        Ok(#(200, "{}"))
      Ok(_) | Error(_) -> reply
    }
  }
  // An internal error may come after the call was made, and so may a reply that
  // cannot be read: the program must not take either for a refusal.
  let answer =
    request_with(send, turn, call, True, script_answer(), judged, Failed)
  case answer == Failed("error: invalid_reply") {
    True -> Failed(unknown_text)
    False -> answer
  }
}

fn request_with(
  send: Send,
  turn: Turn,
  call: ToolCall,
  whole: Bool,
  decoder: Decoder(a),
  judged: fn(Reply) -> Reply,
  failed: fn(String) -> a,
) -> a {
  let body = [
    #("call_id", json.string(call.id)),
    #("tool", json.string(call.name)),
    #("arguments", json.string(call.arguments)),
    #("whole", json.bool(whole)),
  ]
  let key = "send-" <> tools.digest(call.id)
  let once =
    call.name == "machine_command" || string.starts_with(call.name, "browser_")
  let sent =
    hub_client.Call(
      hub_client.path(turn, "send"),
      turn.token,
      key,
      json.to_string(json.object(body)),
      hub_client.timeout_ms,
    )
  let decode = fn(reply) { judged(reply) |> hub_client.decode_reply(decoder) }
  let reply = case once {
    True -> send_once(send, sent, 2) |> decode
    False ->
      hub_repeat.while_unclear(fn() { decode(send(sent)) }, turn.claim_seconds)
  }
  case reply {
    Ok(answer) -> answer
    Error(error) ->
      case agent_loop.denied_code(error) {
        Some(code) -> failed("error: " <> code)
        None -> failed(unknown_text)
      }
  }
}

/// Only a version refusal proves the hub never dispatched this command.
fn send_once(send: Send, call: hub_client.Call, retries: Int) -> Reply {
  let reply = send(call)
  case retries > 0 && protocol.refused(reply) {
    True -> {
      hub_repeat.pause(100)
      send_once(send, call, retries - 1)
    }
    False -> reply
  }
}
