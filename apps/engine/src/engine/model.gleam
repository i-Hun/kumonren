//// The model port of the turn loop. The messages of a request are the working
//// copy that the hub prepares, not those the loop holds: the copy is what the
//// model edited and what fits its context.

import agent_loop.{type Completion, type ModelRequest, type PortError}
import engine/hub_client.{type Send, type Turn}
import engine/journal
import engine/model_calls
import gleam/bit_array
import gleam/bool
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json
import gleam/option.{None, Some}
import gleam/result

/// The hub could not prepare a request. The turn has not failed: its lease runs
/// out and another engine continues it.
pub const hub_unavailable = "hub_unavailable"

/// The engine is about to stop, so it sends nothing new. The turn has not
/// failed: another engine continues it.
pub const draining = "engine_draining"

/// Prepares the messages at the hub and pays for the answer. The same request
/// number has the same key, so a repeat after a restart gets the saved answer.
pub fn complete(
  send: Send,
  turn: Turn,
  request: ModelRequest,
  pause_ms: Int,
  is_draining: fn() -> Bool,
) -> Result(Completion, PortError) {
  let tools = agent_loop.tools_json(request.tools)
  let tools_bytes = bit_array.byte_size(<<tools:utf8>>)
  let summary_key = fn(through) {
    let key = "summary-" <> int.to_string(through)
    case through < 0 {
      True -> key <> "-" <> int.to_string(tools_bytes)
      False -> key
    }
  }
  let ask = fn(key, messages, visibility) {
    // Both parts are JSON already.
    let input =
      "{\"messages\":"
      <> agent_loop.messages_json(messages)
      <> ",\"tools\":"
      <> tools
      <> "}"
    model_calls.ask_model(send, turn, key:, input:, visibility:, pause_ms:)
  }
  use messages <- result.try(
    agent_loop.prepare_request(
      prepare: fn() {
        use <- bool.guard(is_draining(), Error(agent_loop.denied(draining)))
        prepare(send, turn, tools_bytes) |> known
      },
      summarize: fn(through, messages) {
        use <- bool.guard(is_draining(), Error(agent_loop.denied(draining)))
        let key = summary_key(through)
        case through < 0 {
          True ->
            model_calls.session_summary(send, turn, key, tools_bytes, pause_ms)
          False ->
            ask(key, messages, model_calls.Hidden)
            |> result.map(fn(reply) { reply.text })
        }
      },
      record: fn(through, text) {
        journal.record_summary(send, turn, summary_key(through), through, text)
        |> known
      },
    ),
  )
  use <- bool.guard(is_draining(), Error(agent_loop.denied(draining)))
  use reply <- result.map(ask(
    "model-" <> int.to_string(request.number),
    messages,
    model_calls.Shown,
  ))
  let finish = case reply.extent, reply.tool_calls {
    model_calls.Cut, _ -> agent_loop.length_limit
    model_calls.Whole, [] -> agent_loop.stopped
    model_calls.Whole, [_, ..] -> agent_loop.tool_use
  }
  agent_loop.completion(reply.text, reply.reasoning, reply.tool_calls, finish)
}

/// Keeps an unreachable hub apart from an unknown outcome of a paid request,
/// which ends the turn.
fn known(outcome: Result(a, PortError)) -> Result(a, PortError) {
  use error <- result.map_error(outcome)
  case agent_loop.denied_code(error) {
    Some(_) -> error
    None -> agent_loop.denied(hub_unavailable)
  }
}

fn prepare(
  send: Send,
  turn: Turn,
  tools_bytes: Int,
) -> Result(agent_loop.Prepared, PortError) {
  hub_client.post(
    send,
    turn,
    "context",
    "context",
    [#("tools_bytes", json.int(tools_bytes))],
    prepared_decoder(),
  )
}

fn prepared_decoder() -> Decoder(agent_loop.Prepared) {
  let messages = decode.list(journal.message_decoder())
  use state <- decode.field("state", decode.string)
  case state {
    "ready" -> decode.at(["messages"], messages) |> decode.map(agent_loop.ready)
    "summarize" -> {
      use through <- decode.field("through", decode.int)
      use source <- decode.field("source", messages)
      use tokens <- decode.field("summary_tokens", decode.int)
      use bytes <- decode.field("summary_bytes", decode.int)
      decode.success(agent_loop.summarize(through:, source:, tokens:, bytes:))
    }
    _ -> decode.failure(agent_loop.ready([]), "a known state")
  }
}
