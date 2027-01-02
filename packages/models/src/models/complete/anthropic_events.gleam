//// Reads a streamed reply of the Messages API of Anthropic, event by event.
//// Pure.

import gleam/bit_array
import gleam/bool
import gleam/dynamic/decode.{type Decoder}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import models/complete/kept
import models/complete/native.{type Ended, Ended}
import models/complete/reply
import models/domain
import models/input

/// What has arrived of one reply.
pub opaque type Events {
  Events(
    model: String,
    /// The newest first. A block ends before the next one begins.
    blocks: List(Block),
    counts: Counts,
    stop: Option(String),
  )
}

/// The newest piece of a text first.
type Block {
  Text(List(String))
  Thinking(text: List(String), signature: List(String))
  ToolUse(id: String, name: String, input: String, pieces: List(String))
  Redacted(Json)
  /// Of a kind that nothing here asks for.
  Unknown
}

/// `input` leaves out what the cache read and wrote. Each count is of the
/// reply so far, so a later one replaces an earlier one.
type Counts {
  Counts(
    input: Option(Int),
    read: Option(Int),
    written: Option(Int),
    output: Option(Int),
  )
}

type Event {
  Started(model: String, counts: Counts)
  Opened(Block)
  Grew(Growth)
  Stopped(reason: Option(String), counts: Counts)
  Failed(kind: String, message: String)
  Skipped
}

type Growth {
  MoreText(String)
  MoreThinking(String)
  MoreSignature(String)
  MoreInput(String)
  NoGrowth
}

const no_counts = Counts(None, None, None, None)

pub fn new() -> Events {
  Events(model: "", blocks: [], counts: no_counts, stop: None)
}

pub fn model(events: Events) -> String {
  events.model
}

pub fn take(
  events: Events,
  data: BitArray,
) -> Result(#(Events, String), domain.Failure) {
  use event <- result.try(
    json.parse_bits(data, event_decoder())
    |> result.replace_error(domain.Lost("invalid_reply")),
  )
  let same = fn(events) { Ok(#(events, "")) }
  case event {
    Started(model:, counts:) -> same(Events(..events, model:, counts:))
    Opened(block) -> {
      let text = case block {
        Text([text]) -> text
        Text(_) | Thinking(..) | ToolUse(..) | Redacted(_) | Unknown -> ""
      }
      Ok(#(Events(..events, blocks: [block, ..events.blocks]), text))
    }
    Grew(growth) -> {
      use blocks <- result.map(case events.blocks {
        [block, ..rest] ->
          grown(block, growth) |> result.map(list.prepend(rest, _))
        [] -> Error(domain.Lost("invalid_reply"))
      })
      let text = case growth {
        MoreText(text) -> text
        MoreThinking(_) | MoreSignature(_) | MoreInput(_) | NoGrowth -> ""
      }
      #(Events(..events, blocks:), text)
    }
    Stopped(reason:, counts:) ->
      same(
        Events(
          ..events,
          stop: option.or(reason, events.stop),
          counts: Counts(
            input: option.or(counts.input, events.counts.input),
            read: option.or(counts.read, events.counts.read),
            written: option.or(counts.written, events.counts.written),
            output: option.or(counts.output, events.counts.output),
          ),
        ),
      )
    Failed(kind:, message:) -> Error(failure(kind, message))
    Skipped -> same(events)
  }
}

fn grown(block: Block, growth: Growth) -> Result(Block, domain.Failure) {
  let wrong = Error(domain.Lost("invalid_reply"))
  case block {
    Unknown | Redacted(_) -> Ok(block)
    Text(pieces) ->
      case growth {
        NoGrowth -> Ok(block)
        MoreText(more) -> Ok(Text([more, ..pieces]))
        MoreThinking(_) | MoreSignature(_) | MoreInput(_) -> wrong
      }
    Thinking(text:, signature:) ->
      case growth {
        NoGrowth -> Ok(block)
        MoreThinking(more) -> Ok(Thinking([more, ..text], signature))
        MoreSignature(more) -> Ok(Thinking(text, [more, ..signature]))
        MoreText(_) | MoreInput(_) -> wrong
      }
    ToolUse(pieces:, ..) ->
      case growth {
        NoGrowth -> Ok(block)
        MoreInput(more) -> Ok(ToolUse(..block, pieces: [more, ..pieces]))
        MoreText(_) | MoreThinking(_) | MoreSignature(_) -> wrong
      }
  }
}

/// A closed connection looks like the end of a reply, so the reply must have
/// said why it stopped.
pub fn ended(events: Events) -> Result(Ended, domain.Failure) {
  use reason <- result.try(option.to_result(
    events.stop,
    domain.Lost("connection"),
  ))
  use <- bool.guard(events.model == "", Error(domain.Lost("invalid_reply")))
  let finish = case reason {
    "max_tokens" | "model_context_window_exceeded" -> reply.Cut
    "refusal" -> reply.Declined
    _ -> reply.Stopped
  }
  Ok(Ended(
    model: events.model,
    parts: list.reverse(events.blocks) |> list.map(part) |> option.values,
    finish:,
    usage: usage(events.counts),
  ))
}

/// A block of reasoning that the output limit cut has no signature, and the
/// provider takes none back without one.
fn part(block: Block) -> Option(kept.Part) {
  let joined = fn(pieces) { pieces |> list.reverse |> string.concat }
  case block {
    Text(pieces) ->
      case joined(pieces) {
        "" -> None
        text -> Some(kept.Wrote(text, phase: ""))
      }
    Thinking(text:, signature:) ->
      case joined(signature) {
        "" -> None
        signature ->
          json.object([
            #("type", json.string("thinking")),
            #("thinking", json.string(joined(text))),
            #("signature", json.string(signature)),
          ])
          |> kept.Thought
          |> Some
      }
    Redacted(block) -> Some(kept.Thought(block))
    ToolUse(id:, name:, input:, pieces:) -> {
      let arguments = case joined(pieces) {
        "" -> input
        pieces -> pieces
      }
      Some(kept.Called(input.ToolCall(id:, name:, arguments:)))
    }
    Unknown -> None
  }
}

/// A reply without counts is paid all the same: 0 keeps its maximum counted.
fn usage(counts: Counts) -> reply.Usage {
  let count = option.unwrap(_, 0)
  let read_tokens = count(counts.read)
  let write_tokens = count(counts.written)
  let input_tokens = count(counts.input) + read_tokens + write_tokens
  reply.Usage(
    input_tokens:,
    output_tokens: count(counts.output),
    cache: domain.cache(input_tokens, read_tokens:, write_tokens:),
  )
}

/// An error after the answer began may come with a bill, so no such failure
/// says that surely nothing was made.
fn failure(kind: String, message: String) -> domain.Failure {
  let status = case kind {
    "overloaded_error" -> Ok(529)
    "rate_limit_error" -> Ok(429)
    "api_error" -> Ok(500)
    "invalid_request_error" -> Ok(400)
    "request_too_large" -> Ok(413)
    "authentication_error" -> Ok(401)
    "billing_error" -> Ok(402)
    "permission_error" -> Ok(403)
    "not_found_error" -> Ok(404)
    _ -> Error(Nil)
  }
  case status {
    Ok(400) if kind == "invalid_request_error" ->
      case is_too_long(message) {
        True -> domain.ContextOverflow
        False -> domain.Unproven(400, domain.NotAsked)
      }
    Ok(status) -> domain.Unproven(status, domain.NotAsked)
    Error(Nil) if kind == "timeout_error" -> domain.Lost("timeout")
    Error(Nil) -> domain.Lost("invalid_reply")
  }
}

pub fn too_long(body: BitArray) -> Bool {
  use <- bool.guard(bit_array.byte_size(body) > reply.byte_limit, False)
  case json.parse_bits(body, event_decoder()) {
    Ok(Failed(kind:, message:)) ->
      kind == "invalid_request_error" && is_too_long(message)
    Ok(Started(..))
    | Ok(Opened(_))
    | Ok(Grew(_))
    | Ok(Stopped(..))
    | Ok(Skipped)
    | Error(_) -> False
  }
}

/// The provider has no code of its own for this refusal, only these words.
fn is_too_long(message: String) -> Bool {
  string.contains(message, "prompt is too long")
  || string.contains(message, "exceed context limit")
}

fn event_decoder() -> Decoder(Event) {
  use kind <- decode.field("type", decode.string)
  case kind {
    "message_start" ->
      decode.at(["message"], {
        use model <- decode.field("model", decode.string)
        use counts <- or_none("usage", no_counts, counts_decoder())
        decode.success(Started(model:, counts:))
      })
    "content_block_start" ->
      decode.at(["content_block"], block_decoder()) |> decode.map(Opened)
    "content_block_delta" ->
      decode.at(["delta"], growth_decoder()) |> decode.map(Grew)
    "message_delta" -> {
      use reason <- decode.field("delta", {
        use reason <- or_none(
          "stop_reason",
          None,
          decode.map(decode.string, Some),
        )
        decode.success(reason)
      })
      use counts <- or_none("usage", no_counts, counts_decoder())
      decode.success(Stopped(reason:, counts:))
    }
    "error" ->
      decode.at(["error"], {
        use kind <- decode.field("type", decode.string)
        use message <- or_none("message", "", decode.string)
        decode.success(Failed(kind:, message:))
      })
    // `ping`, the end of a block or of the message, and kinds to come.
    _ -> decode.success(Skipped)
  }
}

fn block_decoder() -> Decoder(Block) {
  use kind <- decode.field("type", decode.string)
  case kind {
    "text" -> {
      use text <- or_none("text", "", decode.string)
      decode.success(Text([text]))
    }
    "thinking" -> {
      use text <- or_none("thinking", "", decode.string)
      use signature <- or_none("signature", "", decode.string)
      decode.success(Thinking([text], [signature]))
    }
    "redacted_thinking" -> input.tree_decoder() |> decode.map(Redacted)
    "tool_use" -> {
      use id <- decode.field("id", decode.string)
      use name <- decode.field("name", decode.string)
      use input <- or_none("input", json.object([]), input.tree_decoder())
      decode.success(ToolUse(id, name, json.to_string(input), []))
    }
    _ -> decode.success(Unknown)
  }
}

fn growth_decoder() -> Decoder(Growth) {
  use kind <- decode.field("type", decode.string)
  let text = fn(name, growth) {
    decode.at([name], decode.string) |> decode.map(growth)
  }
  case kind {
    "text_delta" -> text("text", MoreText)
    "thinking_delta" -> text("thinking", MoreThinking)
    "signature_delta" -> text("signature", MoreSignature)
    "input_json_delta" -> text("partial_json", MoreInput)
    _ -> decode.success(NoGrowth)
  }
}

fn counts_decoder() -> Decoder(Counts) {
  let count = fn(name, next) {
    or_none(name, None, decode.map(decode.int, Some), next)
  }
  use input <- count("input_tokens")
  use read <- count("cache_read_input_tokens")
  use written <- count("cache_creation_input_tokens")
  use output <- count("output_tokens")
  decode.success(Counts(input:, read:, written:, output:))
}

/// A field that may be absent or null.
fn or_none(
  name: String,
  absent: a,
  decoder: Decoder(a),
  next: fn(a) -> Decoder(b),
) -> Decoder(b) {
  use found <- decode.optional_field(name, None, decode.optional(decoder))
  next(option.unwrap(found, absent))
}
