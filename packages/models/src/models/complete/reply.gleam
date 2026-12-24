//// One complete reply of an OpenAI-compatible provider, whole or put together
//// from a stream, and the answer that the hub makes of it.

import gleam/dynamic/decode.{type Decoder}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None}
import gleam/result
import models/domain
import models/input

/// A longer reply is refused, whole or streamed. A whole one is not even read
/// as JSON: Erlang cannot decode huge numbers.
pub const byte_limit = 1_000_000

/// A reply with one choice. Tool names are still those of the wire.
pub type Reply {
  Reply(
    model: String,
    content: String,
    reasoning: String,
    calls: List(input.ToolCall),
    finish: Finish,
    input_tokens: Int,
    output_tokens: Int,
  )
}

/// For a whole body that is no longer than `byte_limit`.
pub fn parse(body: BitArray) -> Result(Reply, json.DecodeError) {
  json.parse_bits(from: body, using: decoder())
}

/// The output is the JSON that `models.openai_provider` describes, with the
/// tool names of the request.
pub fn answer(reply: Reply, tools: List(input.Tool)) -> domain.Answer {
  let output =
    json.object([
      #("content", json.string(reply.content)),
      #("reasoning", json.string(reply.reasoning)),
      #("tool_calls", json.array(reply.calls, call_json(_, tools))),
      #("cut", json.bool(reply.finish == Cut)),
    ])
  domain.Answer(
    model: reply.model,
    output: json.to_string(output),
    input_tokens: reply.input_tokens,
    output_tokens: reply.output_tokens,
  )
}

/// The name of the declared tool, not the one of the wire.
fn call_json(call: input.ToolCall, tools: List(input.Tool)) -> Json {
  let name =
    list.find(tools, fn(tool) { input.wire_name(tool.name) == call.name })
    |> result.map(fn(tool) { tool.name })
    |> result.unwrap(call.name)
  json.object([
    #("id", json.string(call.id)),
    #("name", json.string(name)),
    #("arguments", json.string(call.arguments)),
  ])
}

/// Exactly one choice. A reply without token counts keeps the maximum counted:
/// the counts are then 0.
fn decoder() -> Decoder(Reply) {
  use model <- decode.field("model", decode.string)
  use choices <- decode.field("choices", decode.list(choice_decoder()))
  use usage <- decode.optional_field(
    "usage",
    None,
    decode.optional(usage_decoder()),
  )
  let #(input_tokens, output_tokens) = option.unwrap(usage, #(0, 0))
  let #(content, reasoning, calls, finish) = case choices {
    [choice] -> choice
    _ -> #("", "", [], Pending)
  }
  let reply =
    Reply(
      model:,
      content:,
      reasoning:,
      calls:,
      finish:,
      input_tokens:,
      output_tokens:,
    )
  case choices {
    [_] -> decode.success(reply)
    _ -> decode.failure(reply, "one choice")
  }
}

fn choice_decoder() -> Decoder(#(String, String, List(input.ToolCall), Finish)) {
  use #(content, reasoning, calls) <- decode.field("message", message_decoder())
  use finish <- finish_reason()
  decode.success(#(content, reasoning, calls, finish))
}

/// Why the provider ended the reply. `Pending` means that it did not say.
pub type Finish {
  Pending
  Stopped
  /// The output limit ended the reply.
  Cut
}

/// A missing or null reason does not end a stream or mark a whole reply as cut.
pub fn finish_reason(next: fn(Finish) -> Decoder(a)) -> Decoder(a) {
  use reason <- decode.optional_field(
    "finish_reason",
    None,
    decode.optional(decode.string),
  )
  case reason {
    None -> next(Pending)
    option.Some("length") -> next(Cut)
    option.Some(_) -> next(Stopped)
  }
}

fn message_decoder() -> Decoder(#(String, String, List(input.ToolCall))) {
  use content <- decode.optional_field(
    "content",
    None,
    decode.optional(decode.string),
  )
  use reasoning <- decode.optional_field(
    "reasoning_content",
    None,
    decode.optional(decode.string),
  )
  use calls <- decode.optional_field(
    "tool_calls",
    None,
    decode.optional(decode.list(call_decoder())),
  )
  decode.success(#(
    option.unwrap(content, ""),
    option.unwrap(reasoning, ""),
    option.unwrap(calls, []),
  ))
}

fn call_decoder() -> Decoder(input.ToolCall) {
  use id <- decode.field("id", decode.string)
  use name <- decode.subfield(["function", "name"], decode.string)
  use arguments <- decode.subfield(["function", "arguments"], decode.string)
  decode.success(input.ToolCall(id:, name:, arguments:))
}

/// Tokens of the input and of the output.
pub fn usage_decoder() -> Decoder(#(Int, Int)) {
  use input_tokens <- decode.field("prompt_tokens", decode.int)
  use output_tokens <- decode.field("completion_tokens", decode.int)
  decode.success(#(input_tokens, output_tokens))
}
