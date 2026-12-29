//// Ported from oh-my-pi (MIT, © Mario Zechner, Can Bölük,
//// Stencil Labs, Inc.):
//// packages/agent/src/output-budget.ts, commit 268d05b.
////
//// How much output a request may ask for, so prompt plus output fits.

import agent_loop/ports
import agent_loop/run_turn/domain
import agent_loop/tools
import gleam/bit_array
import gleam/int
import gleam/json
import gleam/list

/// A request asks for at least this much, also when the estimate leaves no
/// room.
pub const min_fitted_output_tokens = 1024

/// What the wire format adds to every message.
pub const message_framing_tokens = 16

/// Kept free, because the size of the prompt is an estimate.
pub const output_fit_headway_tokens = 64

const margin_divisor = 10

const bytes_per_token = 4

/// What is left of the context window after the prompt, never more than the
/// limit of the turn.
pub fn max_output_tokens(
  config: domain.Config,
  messages: List(ports.Message),
) -> Int {
  let estimated = estimate_prompt_tokens(messages, config.tools)
  let room = config.context_window - estimated - output_fit_headway_tokens
  int.max(min_fitted_output_tokens, room)
  |> int.min(config.max_output_tokens)
}

/// Rough prompt size: bytes of messages and tool definitions over four, ten
/// percent for tokenizer drift, and framing per message.
pub fn estimate_prompt_tokens(
  messages: List(ports.Message),
  tools: List(tools.Tool),
) -> Int {
  let bytes = message_bytes(messages) + tool_bytes(tools)
  let local = bytes / bytes_per_token
  let margin = { local + margin_divisor - 1 } / margin_divisor
  local + margin + message_framing_tokens * list.length(messages)
}

fn message_bytes(messages: List(ports.Message)) -> Int {
  list.fold(messages, 0, fn(total, message) {
    total
    + case message {
      ports.System(text) -> text_bytes(text)
      ports.User(text) -> text_bytes(text)
      ports.Assistant(text, reasoning, calls) ->
        text_bytes(text) + text_bytes(reasoning) + call_bytes(calls)
      // The hub plans the context and knows what an image takes.
      ports.ToolResult(call_id, content, _) ->
        text_bytes(call_id) + text_bytes(content)
    }
  })
}

fn call_bytes(calls: List(ports.ToolCall)) -> Int {
  list.fold(calls, 0, fn(total, call) {
    total
    + text_bytes(call.id)
    + text_bytes(call.name)
    + text_bytes(call.arguments)
  })
}

fn tool_bytes(tools: List(tools.Tool)) -> Int {
  list.fold(tools, 0, fn(total, tool) {
    total
    + text_bytes(tool.name)
    + text_bytes(tool.description)
    + text_bytes(json.to_string(tool.parameters))
  })
}

fn text_bytes(text: String) -> Int {
  bit_array.byte_size(bit_array.from_string(text))
}
