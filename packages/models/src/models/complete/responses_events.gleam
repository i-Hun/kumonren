//// Reads a streamed reply of the Responses API of OpenAI, event by event.
//// Pure.

import gleam/bool
import gleam/dynamic/decode.{type Decoder}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import models/complete/kept
import models/complete/native.{type Ended, Ended}
import models/complete/reply
import models/domain
import models/input

/// What has arrived of one reply.
pub opaque type Events {
  Events(
    model: String,
    /// The complete items so far, the newest first.
    items: List(Item),
    end: Option(End),
  )
}

/// One item of the output. A message may have several texts.
type Item =
  List(kept.Part)

type End {
  End(finish: reply.Finish, items: List(Item), usage: reply.Usage)
}

type Event {
  Started(model: String)
  /// The words of an answer or of a refusal to answer.
  Said(String)
  Done(Item)
  Finished(model: String, end: End)
  Failed(code: String)
  Skipped
}

pub fn new() -> Events {
  Events(model: "", items: [], end: None)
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
  case event {
    Started(model:) -> Ok(#(Events(..events, model:), ""))
    Said(text) -> Ok(#(events, text))
    Done(item) -> Ok(#(Events(..events, items: [item, ..events.items]), ""))
    Finished(model:, end:) ->
      Ok(#(Events(..events, model:, end: Some(end)), ""))
    Failed(code:) -> Error(failure(code))
    Skipped -> Ok(#(events, ""))
  }
}

/// The last event repeats the items. Only the events of the items surely have
/// the reasoning complete, so they count unless one is missing there.
pub fn ended(events: Events) -> Result(Ended, domain.Failure) {
  use End(finish:, items:, usage:) <- result.try(option.to_result(
    events.end,
    domain.Lost("connection"),
  ))
  use <- bool.guard(events.model == "", Error(domain.Lost("invalid_reply")))
  let items = case list.length(events.items) >= list.length(items) {
    True -> list.reverse(events.items)
    False -> items
  }
  Ok(Ended(model: events.model, parts: apart(items), finish:, usage:))
}

/// What the model said on the way and its answer are messages of their own.
fn apart(items: List(Item)) -> List(kept.Part) {
  let #(parts, _) =
    list.fold(items, #([], False), fn(found, item) {
      let #(parts, said) = found
      case item {
        [kept.Wrote(text:, phase:), ..rest] if said -> #(
          [[kept.Wrote("\n\n" <> text, phase:), ..rest], ..parts],
          True,
        )
        [kept.Wrote(..), ..] -> #([item, ..parts], True)
        _ -> #([item, ..parts], said)
      }
    })
  list.flatten(list.reverse(parts))
}

/// An error after the answer began may come with a bill, so no such failure
/// says that surely nothing was made.
fn failure(code: String) -> domain.Failure {
  case code {
    "context_length_exceeded" -> domain.ContextOverflow
    "rate_limit_exceeded" | "slow_down" -> domain.Unproven(429, domain.NotAsked)
    "server_is_overloaded" -> domain.Unproven(503, domain.NotAsked)
    "server_error" -> domain.Unproven(500, domain.NotAsked)
    _ -> domain.Unproven(400, domain.NotAsked)
  }
}

/// The failures that are the word of the provider about the request.
const declined = [
  "invalid_prompt", "bio_policy", "misalignment_policy_violation",
  "image_content_policy_violation",
]

fn event_decoder() -> Decoder(Event) {
  use kind <- decode.field("type", decode.string)
  case kind {
    "response.created" ->
      decode.at(["response", "model"], decode.string) |> decode.map(Started)
    "response.output_text.delta" | "response.refusal.delta" ->
      decode.at(["delta"], decode.string) |> decode.map(Said)
    "response.output_item.done" ->
      decode.at(["item"], item_decoder()) |> decode.map(Done)
    "response.completed" | "response.incomplete" ->
      decode.at(["response"], response_decoder())
    "response.failed" ->
      decode.at(["response"], {
        use code <- decode.field("error", code_decoder())
        use model <- decode.field("model", decode.string)
        use usage <- or_none("usage", reply.no_usage, usage_decoder())
        decode.success(case list.contains(declined, code) {
          True -> Finished(model:, end: End(reply.Declined, [], usage))
          False -> Failed(code:)
        })
      })
    // The code is at the top or, like that of a refusal, in an object.
    "error" -> {
      use nested <- or_none("error", "", error_decoder())
      use code <- decode.map(code_decoder())
      Failed(case nested {
        "" -> code
        _ -> nested
      })
    }
    _ -> decode.success(Skipped)
  }
}

fn error_decoder() -> Decoder(String) {
  use code <- or_none("code", "", decode.string)
  use kind <- or_none("type", "", decode.string)
  decode.success(case code {
    "" -> kind
    _ -> code
  })
}

fn code_decoder() -> Decoder(String) {
  use code <- or_none("code", "", decode.string)
  decode.success(code)
}

fn response_decoder() -> Decoder(Event) {
  use model <- decode.field("model", decode.string)
  use items <- or_none("output", [], decode.list(item_decoder()))
  use usage <- or_none("usage", reply.no_usage, usage_decoder())
  use status <- or_none("status", "", decode.string)
  use reason <- or_none("incomplete_details", "", {
    use reason <- or_none("reason", "", decode.string)
    decode.success(reason)
  })
  let finish = case status, reason {
    "incomplete", "content_filter" -> reply.Declined
    "incomplete", _ -> reply.Cut
    _, _ -> reply.Stopped
  }
  decode.success(Finished(model:, end: End(finish:, items:, usage:)))
}

fn item_decoder() -> Decoder(Item) {
  use kind <- decode.field("type", decode.string)
  case kind {
    "reasoning" -> {
      use encrypted <- or_none("encrypted_content", "", decode.string)
      use block <- decode.then(input.tree_decoder())
      // The provider has not kept it, so without this it finds nothing.
      decode.success(case encrypted {
        "" -> []
        _ -> [kept.Thought(block)]
      })
    }
    "message" -> {
      use texts <- decode.field("content", decode.list(text_decoder()))
      use phase <- or_none("phase", "", decode.string)
      decode.success(
        list.filter_map(texts, fn(text) {
          case text {
            "" -> Error(Nil)
            _ -> Ok(kept.Wrote(text, phase:))
          }
        }),
      )
    }
    "function_call" -> {
      use id <- decode.field("call_id", decode.string)
      use name <- decode.field("name", decode.string)
      use arguments <- decode.field("arguments", decode.string)
      decode.success([kept.Called(input.ToolCall(id:, name:, arguments:))])
    }
    _ -> decode.success([])
  }
}

/// A refusal is in the words of the model, so it is its answer.
fn text_decoder() -> Decoder(String) {
  decode.one_of(decode.at(["text"], decode.string), [
    decode.at(["refusal"], decode.string),
    decode.success(""),
  ])
}

/// `input_tokens` holds all input, the cached tokens among it.
fn usage_decoder() -> Decoder(reply.Usage) {
  use input_tokens <- decode.field("input_tokens", decode.int)
  use output_tokens <- decode.field("output_tokens", decode.int)
  use #(read_tokens, write_tokens) <- or_none("input_tokens_details", #(0, 0), {
    use read <- or_none("cached_tokens", 0, decode.int)
    use written <- or_none("cache_write_tokens", 0, decode.int)
    decode.success(#(read, written))
  })
  let cache = domain.cache(input_tokens, read_tokens:, write_tokens:)
  decode.success(reply.Usage(input_tokens:, output_tokens:, cache:))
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
