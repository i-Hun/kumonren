//// The model port of the turn loop. The messages of a request are the working
//// copy that the hub prepares, not those the loop holds: the copy is what the
//// model edited and what fits its context.

import agent_loop.{type Completion, type ModelRequest, type PortError}
import engine/hub_client.{type Send, type Turn}
import engine/journal
import engine/model_calls
import gleam/bool
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string

type Copy {
  Copy(messages: List(agent_loop.Message), retry: Int, status_line: Bool)
}

const overflow = "context_overflow"

const too_large = "context_too_large"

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
  let tools_bytes = string.code_unit_size(tools)
  let summary_key = fn(through) {
    let key = "summary-" <> int.to_string(through)
    case through < 0 {
      True -> key <> "-" <> int.to_string(tools_bytes)
      False -> key
    }
  }
  let input = fn(messages) {
    "{\"messages\":"
    <> agent_loop.messages_json(messages)
    <> ",\"tools\":"
    <> tools
    <> "}"
  }
  let ask = fn(key, input, visibility, tool_diagnostics) {
    use <- bool.guard(is_draining(), Error(agent_loop.denied(draining)))
    model_calls.ask_model(
      send,
      turn,
      key:,
      input:,
      tool_diagnostics:,
      visibility:,
      pause_ms:,
    )
  }
  let rebuild = fn() {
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
            ask(key, input(messages), model_calls.Hidden, None)
            |> result.map(fn(reply) { reply.text })
        }
      },
      record: fn(through, text) {
        journal.record_summary(send, turn, summary_key(through), through, text)
        |> known
      },
    )
  }
  use reply <- result.map(send_copy(
    request,
    "model-" <> int.to_string(request.number),
    rebuild,
    input,
    fn(key, input, diagnostics) {
      ask(key, input, model_calls.Shown, diagnostics)
    },
    0,
    None,
  ))
  let finish = case reply.extent, reply.tool_calls {
    model_calls.Cut, _ -> agent_loop.length_limit
    model_calls.Whole, [] -> agent_loop.stopped
    model_calls.Whole, [_, ..] -> agent_loop.tool_use
  }
  agent_loop.completion(reply.text, reply.reasoning, reply.tool_calls, finish)
}

/// Stay inside one loop request: only a complete answer can enter the journal
/// or dispatch tools. A restart learns the last round from the durable plan.
fn send_copy(
  request: ModelRequest,
  base: String,
  rebuild: fn() -> Result(Copy, PortError),
  encode: fn(List(agent_loop.Message)) -> String,
  ask: fn(String, String, option.Option(List(#(String, String)))) ->
    Result(model_calls.Reply, PortError),
  round: Int,
  previous: option.Option(Int),
) -> Result(model_calls.Reply, PortError) {
  let refused = Error(agent_loop.denied(too_large))
  let over = agent_loop.denied(overflow)
  use Copy(messages, resumed, status_line) <- result.try(
    rebuild()
    |> result.map_error(fn(error) {
      case error == over {
        True -> agent_loop.denied(too_large)
        False -> error
      }
    }),
  )
  let input = encode(agent_loop.with_read_notices(request, messages))
  let bytes = string.code_unit_size(input)
  let retry = int.max(round, resumed)
  use <- bool.guard(retry > agent_loop.context_retry_limit, refused)
  use <- bool.guard(
    case previous {
      Some(before) -> bytes >= before
      None -> False
    },
    refused,
  )
  let key = case retry {
    0 -> base
    _ -> base <> "-compact-" <> int.to_string(retry)
  }
  // Even an empty list opts the canonical request into baseline replay.
  let diagnostics = case retry {
    0 -> {
      // The hub's final status message is not a user correction or a journal row.
      let journal_copy = case status_line {
        True -> list.take(messages, list.length(messages) - 1)
        False -> messages
      }
      Some(agent_loop.tool_diagnostics(request, journal_copy))
    }
    _ -> None
  }
  case ask(key, input, diagnostics) {
    Error(error) if error == over -> {
      use <- bool.guard(retry == agent_loop.context_retry_limit, refused)
      // The hub knows the projected wire size; the baseline is not its bound.
      let previous = case diagnostics {
        Some([_, ..]) -> None
        Some([]) | None -> Some(bytes)
      }
      send_copy(request, base, rebuild, encode, ask, retry + 1, previous)
    }
    result -> result
  }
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
) -> Result(agent_loop.Prepared(Copy), PortError) {
  hub_client.post(
    send,
    turn,
    "context",
    "context",
    [#("tools_bytes", json.int(tools_bytes))],
    prepared_decoder(),
  )
}

fn prepared_decoder() -> Decoder(agent_loop.Prepared(Copy)) {
  let messages = decode.list(journal.message_decoder())
  use state <- decode.field("state", decode.string)
  case state {
    "ready" -> {
      use messages <- decode.field("messages", messages)
      use retry <- decode.optional_field("retry", 0, decode.int)
      use status_line <- decode.optional_field(
        "status_line",
        False,
        decode.bool,
      )
      decode.success(agent_loop.ready(Copy(messages, retry, status_line)))
    }
    "summarize" -> {
      use through <- decode.field("through", decode.int)
      use source <- decode.field("source", messages)
      use tokens <- decode.field("summary_tokens", decode.int)
      use bytes <- decode.field("summary_bytes", decode.int)
      decode.success(agent_loop.summarize(through:, source:, tokens:, bytes:))
    }
    _ -> decode.failure(agent_loop.ready(Copy([], 0, False)), "a known state")
  }
}
