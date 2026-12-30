//// The hub route for individual tool dispatches and approval readback.

import agent_loop.{type ToolCall}
import engine/hub_client.{type Send, type Turn}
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
  request_with(send, turn, call, whole, False)
}

/// The program records uncertainty before a single attempt, including after
/// approval. An unclear reply must not go through the generic retry path.
pub fn script_request(send: Send, turn: Turn, call: ToolCall) -> Answer {
  request_with(send, turn, call, True, True)
}

fn request_with(
  send: Send,
  turn: Turn,
  call: ToolCall,
  whole: Bool,
  single: Bool,
) -> Answer {
  let body = [
    #("call_id", json.string(call.id)),
    #("tool", json.string(call.name)),
    #("arguments", json.string(call.arguments)),
    #("whole", json.bool(whole)),
  ]
  let key = "send-" <> tools.digest(call.id)
  let once =
    single
    || call.name == "machine_command"
    || string.starts_with(call.name, "browser_")
  let reply = case once {
    True -> {
      let reply =
        send(hub_client.Call(
          hub_client.path(turn, "send"),
          turn.token,
          key,
          json.to_string(json.object(body)),
          hub_client.timeout_ms,
        ))
      case reply {
        Ok(#(status, _)) if single && status >= 500 ->
          Error(agent_loop.unavailable())
        _ -> {
          let decoder = case single {
            True -> script_answer()
            False -> answer()
          }
          hub_client.decode_reply(reply, decoder)
        }
      }
    }
    False -> hub_client.post(send, turn, "send", key, body, answer())
  }
  case reply {
    Ok(answer) -> answer
    Error(error) ->
      case agent_loop.denied_code(error) {
        Some("invalid_reply") if single -> Failed(unknown_text)
        Some(code) -> Failed("error: " <> code)
        None -> Failed(unknown_text)
      }
  }
}
