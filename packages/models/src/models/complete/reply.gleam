//// One complete reply of an OpenAI-compatible provider, whole or put together
//// from a stream, and the answer that the hub makes of it.

import gleam/bit_array
import gleam/dynamic/decode.{type Decoder}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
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
    /// What the model thought, or what `models/complete/kept` keeps of it.
    reasoning: String,
    calls: List(input.ToolCall),
    finish: Finish,
    input_tokens: Int,
    output_tokens: Int,
    cache: domain.Cache,
  )
}

/// The token counts of a reply.
pub type Usage {
  Usage(input_tokens: Int, output_tokens: Int, cache: domain.Cache)
}

pub const no_usage = Usage(0, 0, domain.no_cache)

/// For a whole body that is no longer than `byte_limit`.
pub fn parse(body: BitArray) -> Result(Reply, domain.Failure) {
  let envelope = {
    use failure <- decode.then(report())
    case failure {
      None -> decode.map(decoder(), Ok)
      Some(failure) -> decode.success(Error(failure))
    }
  }
  use parsed <- result.try(
    json.parse_bits(from: body, using: envelope)
    |> result.replace_error(domain.Lost("invalid_reply")),
  )
  parsed
}

/// A malformed or oversized HTTP refusal keeps its ordinary status.
pub fn context_refusal(body: BitArray) -> Bool {
  bit_array.byte_size(body) <= byte_limit
  && json.parse_bits(from: body, using: report())
  == Ok(Some(domain.ContextOverflow))
}

/// Whole replies and stream events share the error envelope. An error mixed
/// with any choice, output or usage cannot authorize another paid request.
pub fn report() -> Decoder(Option(domain.Failure)) {
  use error <- decode.optional_field(
    "error",
    None,
    decode.optional(context_error()),
  )
  use output <- decode.optional_field(
    "output",
    None,
    decode.optional(decode.dynamic),
  )
  let invalid = Some(domain.Lost("invalid_reply"))
  case error, output {
    None, None -> decode.success(None)
    Some(True), None -> {
      use choices <- decode.optional_field(
        "choices",
        [],
        decode.list(decode.dynamic),
      )
      use usage <- decode.optional_field(
        "usage",
        None,
        decode.optional(decode.dynamic),
      )
      case choices, usage {
        [], None -> decode.success(Some(domain.ContextOverflow))
        _, _ -> decode.success(invalid)
      }
    }
    _, _ -> decode.success(invalid)
  }
}

/// Only exact machine-readable identifiers count. LiteLLM can also give
/// a numeric status as the code alongside the specific error type.
fn context_error() -> Decoder(Bool) {
  let identifier =
    decode.one_of(decode.map(decode.string, context_code), [
      decode.success(False),
    ])
  use code <- decode.optional_field("code", False, identifier)
  use kind <- decode.optional_field("type", False, identifier)
  decode.success(code || kind)
}

fn context_code(code: String) -> Bool {
  case code {
    "context_length_exceeded"
    | "context_window_exceeded"
    | "context_window_exceeded_error"
    | "ContextWindowExceededError" -> True
    _ -> False
  }
}

/// The output is the JSON that `models.openai_provider` describes, with the
/// tool names of the request.
pub fn answer(reply: Reply, tools: List(input.Tool)) -> domain.Answer {
  let declined = case reply.finish {
    Declined -> [#("declined", json.bool(True))]
    Pending | Stopped | Cut -> []
  }
  let output =
    json.object([
      #("content", json.string(reply.content)),
      #("reasoning", json.string(reply.reasoning)),
      #("tool_calls", json.array(reply.calls, call_json(_, tools))),
      #("cut", json.bool(reply.finish == Cut)),
      ..declined
    ])
  domain.Answer(
    model: reply.model,
    output: json.to_string(output),
    input_tokens: reply.input_tokens,
    output_tokens: reply.output_tokens,
    cache: reply.cache,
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
  let Usage(input_tokens:, output_tokens:, cache:) =
    option.unwrap(usage, no_usage)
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
      cache:,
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
  /// The provider would not answer, and what came is no answer.
  Declined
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

/// The counts of the OpenAI format as LiteLLM fills it: `prompt_tokens` holds
/// all input, `cached_tokens` the part read from the cache of the provider and
/// `cache_creation_input_tokens` the part written into it. A provider without a
/// cache leaves the last two out.
pub fn usage_decoder() -> Decoder(Usage) {
  use input_tokens <- decode.field("prompt_tokens", decode.int)
  use output_tokens <- decode.field("completion_tokens", decode.int)
  use read <- decode.optional_field(
    "prompt_tokens_details",
    0,
    decode.one_of(cached_decoder(), [decode.success(0)]),
  )
  use written <- decode.optional_field(
    "cache_creation_input_tokens",
    0,
    count_or_zero(),
  )
  let cache =
    domain.cache(input_tokens, read_tokens: read, write_tokens: written)
  decode.success(Usage(input_tokens:, output_tokens:, cache:))
}

fn cached_decoder() -> Decoder(Int) {
  use cached <- decode.optional_field("cached_tokens", 0, count_or_zero())
  decode.success(cached)
}

/// The reply is paid for, so a count of the cache that cannot be read is no
/// reason to refuse it.
fn count_or_zero() -> Decoder(Int) {
  decode.one_of(decode.int, [decode.success(0)])
}
