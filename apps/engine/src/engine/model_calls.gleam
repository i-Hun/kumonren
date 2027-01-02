//// The paid model requests of a turn. The hub pays once for a key, so a request
//// without a clear reply is repeated with the same key and body.

import agent_loop.{type PortError, type ToolCall}
import engine/http_reply
import engine/hub_client.{type Send, type Turn, Call}
import engine/hub_repeat
import engine/protocol
import engine/wire
import gleam/bool
import gleam/dynamic/decode.{type Decoder}
import gleam/json.{type Json}
import gleam/option.{type Option, None, Some}
import gleam/result

/// Longer than the longest series of sends of one model request in the hub
/// (`turn_wait_ms` in `hub/model_retry`).
pub const model_timeout_ms = 1_830_000

/// The first model try plus one each second of that wait: for a send that may
/// still be on its way, `already_requested` or a lost connection.
const model_attempts = 1831

/// A busy hub sent nothing, so it is asked no longer than one model timeout.
const busy_attempts = 631

/// The provider would not answer, and would not answer a repeat either.
const declined_code = "model_declined"

/// What the model answered: a text, or calls of tools.
pub type Reply {
  Reply(
    text: String,
    reasoning: String,
    tool_calls: List(ToolCall),
    extent: Extent,
  )
}

/// Whether an answer of the model is complete.
pub type Extent {
  Whole
  /// The output limit ended the answer.
  Cut
}

/// Whether a person who watches the turn may see the text while the model
/// writes it.
pub type Visibility {
  Shown
  Hidden
}

/// The hub builds this paid input from successful exchanges and returns the
/// text it has already saved. No tools or current-turn messages travel here.
pub fn session_summary(
  send: Send,
  turn: Turn,
  key: String,
  tools_bytes: Int,
  pause_ms: Int,
) -> Result(String, PortError) {
  model_post(
    send,
    turn,
    key,
    [
      #("model", json.string(turn.model)),
      #("tools_bytes", json.int(tools_bytes)),
    ],
    decode.at(["summary"], decode.string),
    pause_ms,
  )
}

/// One paid model request. The hub answers a repeat of the same key and input
/// with the saved answer and pays once.
pub fn ask_model(
  send: Send,
  turn: Turn,
  key key: String,
  input input: String,
  tool_diagnostics tool_diagnostics: Option(List(#(String, String))),
  visibility visibility: Visibility,
  pause_ms model_pause_ms: Int,
) -> Result(Reply, PortError) {
  let diagnostics = case tool_diagnostics {
    None -> []
    Some(items) -> [
      #(
        "tool_diagnostics",
        json.array(items, fn(item) {
          json.object([
            #("call_id", json.string(item.0)),
            #("text", json.string(item.1)),
          ])
        }),
      ),
    ]
  }
  let fields = [
    #("model", json.string(turn.model)),
    #("input", json.string(input)),
    ..diagnostics
  ]
  use output <- result.try(model_post(
    send,
    turn,
    key,
    case visibility {
      Shown -> [#("show_text", json.bool(True)), ..fields]
      Hidden -> fields
    },
    decode.at(["output"], decode.string),
    model_pause_ms,
  ))
  let declined = decode.optionally_at(["declined"], False, decode.bool)
  use <- bool.guard(
    json.parse(output, declined) == Ok(True),
    Error(agent_loop.denied(declined_code)),
  )
  json.parse(output, reply_decoder())
  |> result.replace_error(agent_loop.denied("invalid_reply"))
}

fn reply_decoder() -> Decoder(Reply) {
  use text <- decode.field("content", decode.string)
  // An answer saved before the reasoning was kept has none.
  use reasoning <- decode.optional_field("reasoning", "", decode.string)
  use tool_calls <- decode.field("tool_calls", decode.list(wire.call_decoder()))
  // An answer saved before this field was kept counts as whole.
  use extent <- decode.optional_field(
    "cut",
    Whole,
    decode.map(decode.bool, fn(cut) {
      case cut {
        True -> Cut
        False -> Whole
      }
    }),
  )
  decode.success(Reply(text:, reasoning:, tool_calls:, extent:))
}

/// A repeat of a model call that already reached the hub waits for the first
/// answer to be saved. `already_requested` and a lost connection, which may
/// hide a call that reached the hub, are repeated with the same key and body;
/// so is `try_again` of a busy hub, which hides no paid answer: see
/// `hub/refused_call`. The same goes for a hub of another version. Every other refusal stops at once. At least a second
/// apart, the tries last longer than the hub takes to give a send up as
/// abandoned.
fn model_post(
  send: Send,
  turn: Turn,
  key: String,
  body: List(#(String, Json)),
  decoder: Decoder(a),
  pause_ms: Int,
) -> Result(a, PortError) {
  let text = json.object(body) |> json.to_string
  model_try(
    send,
    turn,
    key,
    text,
    decoder,
    model_attempts,
    busy_attempts,
    pause_ms,
  )
}

fn model_try(
  send: Send,
  turn: Turn,
  key: String,
  text: String,
  decoder: Decoder(a),
  attempts: Int,
  busy: Int,
  pause_ms: Int,
) -> Result(a, PortError) {
  let outcome =
    send(Call(
      hub_client.path(turn, "model-calls"),
      turn.token,
      key,
      text,
      timeout_ms: model_timeout_ms,
    ))
  let busy = case is_busy(outcome) {
    True -> busy - 1
    False -> busy
  }
  case attempts > 1 && busy > 0 && no_answer_yet(outcome) {
    True -> {
      hub_repeat.pause(pause_ms)
      model_try(send, turn, key, text, decoder, attempts - 1, busy, pause_ms)
    }
    False -> hub_client.decode_reply(outcome, decoder)
  }
}

fn no_answer_yet(outcome: http_reply.Reply) -> Bool {
  case outcome {
    Error(_) -> True
    Ok(#(409, reply)) -> hub_client.code_of(409, reply) == "already_requested"
    Ok(_) -> is_busy(outcome)
  }
}

fn is_busy(outcome: http_reply.Reply) -> Bool {
  case outcome {
    Ok(#(503, reply)) ->
      hub_client.code_of(503, reply) == "try_again" || protocol.refused(outcome)
    Ok(_) | Error(_) -> False
  }
}
