//// The history of a turn as JSON, the same for writing and for reading. The
//// engine never sees the numbers and the checkpoints of the history: its
//// journal is every other event in order.

import gleam/bit_array
import gleam/dynamic/decode.{type Decoder}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}

import history.{
  type Event, type Message, type Recorded, type ToolCall, CallHeld, CallStarted,
  Compacted, ModelReply, Said, Summarized, System, ToolCall, ToolResult, User,
}
import images

/// Every event but the checkpoints.
pub fn journal(events: List(Recorded)) -> Json {
  list.filter_map(events, fn(recorded) {
    case recorded.event {
      Said(message) -> Ok(message_json(message))
      CallStarted(call_id:) -> Ok(mark("started", call_id))
      CallHeld(call_id:) -> Ok(mark("held", call_id))
      Compacted(_) -> Error(Nil)
    }
  })
  |> json.preprocessed_array
}

/// The messages of a working copy, in the form that the journal has.
pub fn messages(messages: List(Message)) -> Json {
  json.array(messages, message_json)
}

fn message_json(message: Message) -> Json {
  case message {
    System(text) -> object("system", [#("text", json.string(text))])
    User(text) -> object("user", [#("text", json.string(text))])
    ModelReply(text:, reasoning:, tool_calls:) ->
      object("assistant", [
        #("text", json.string(text)),
        #("reasoning", json.string(reasoning)),
        #("tool_calls", json.array(tool_calls, call_json)),
      ])
    ToolResult(call_id:, content:, image:) -> {
      let image = case image {
        None -> []
        Some(name) -> [#("image", json.string(name))]
      }
      object("tool_result", [
        #("call_id", json.string(call_id)),
        #("content", json.string(content)),
        ..image
      ])
    }
  }
}

fn mark(kind: String, call_id: String) -> Json {
  object(kind, [#("call_id", json.string(call_id))])
}

fn object(kind: String, fields: List(#(String, Json))) -> Json {
  json.object([#("kind", json.string(kind)), ..fields])
}

fn call_json(call: ToolCall) -> Json {
  json.object([
    #("id", json.string(call.id)),
    #("name", json.string(call.name)),
    #("arguments", json.string(call.arguments)),
  ])
}

/// Messages offered under a live claim, in their inbox order.
pub fn corrections(messages: List(#(Int, String))) -> Json {
  json.array(messages, fn(message) {
    json.object([
      #("sequence", json.int(message.0)),
      #("text", json.string(message.1)),
    ])
  })
}

/// Only a suffix of user messages can acknowledge the inbox. Their text goes
/// to the journal; their sequence numbers identify the exact rows to consume.
pub fn batch_decoder() -> Decoder(#(List(Event), List(#(Int, String)))) {
  let tagged = {
    use event <- decode.then(event_decoder())
    use sequence <- decode.optional_field(
      "sequence",
      None,
      decode.map(decode.int, Some),
    )
    decode.success(#(event, sequence))
  }
  use items <- decode.then(decode.at(["events"], decode.list(tagged)))
  let batch =
    list.try_fold(items, #([], []), fn(acc, item) {
      let #(events, corrections) = acc
      let #(event, sequence) = item
      case sequence, corrections {
        None, [] -> Ok(#([event, ..events], []))
        Some(n), _ if n > 0 ->
          case event {
            Said(User(text)) ->
              Ok(#([event, ..events], [#(n, text), ..corrections]))
            Said(System(_))
            | Said(ModelReply(..))
            | Said(ToolResult(..))
            | Compacted(_)
            | CallStarted(_)
            | CallHeld(_) -> Error(Nil)
          }
        _, _ -> Error(Nil)
      }
    })
  case batch {
    Ok(#(events, corrections)) ->
      decode.success(#(list.reverse(events), list.reverse(corrections)))
    Error(Nil) -> decode.failure(#([], []), "corrections at the end of a batch")
  }
}

pub fn has_receipt(
  rows: List(#(Recorded, Option(String))),
  cut: Int,
  text: String,
) -> Bool {
  let expected = Compacted(Summarized(cut, text))
  list.any(rows, fn(pair) {
    case pair.1 {
      Some("handoff:" <> _) -> pair.0.event == expected
      Some(_) | None -> False
    }
  })
}

pub fn is_summary(event: Event) -> Bool {
  case event {
    Compacted(Summarized(..)) -> True
    Compacted(history.ResultRemoved(..))
    | Compacted(history.ResultShortened(..))
    | Compacted(history.ResultRetold(..))
    | Said(_)
    | CallStarted(_)
    | CallHeld(_) -> False
  }
}

/// What the engine may write. An edit of a result has a route of its own.
pub fn event_decoder() -> Decoder(Event) {
  use kind <- decode.field("kind", decode.string)
  case kind {
    "system" -> text() |> decode.map(fn(text) { Said(System(text)) })
    "user" -> text() |> decode.map(fn(text) { Said(User(text)) })
    "assistant" -> {
      use text <- decode.field("text", decode.string)
      // An engine from before the reasoning was kept writes none.
      use reasoning <- decode.optional_field("reasoning", "", decode.string)
      use tool_calls <- decode.field("tool_calls", decode.list(call_decoder()))
      decode.success(Said(ModelReply(text:, reasoning:, tool_calls:)))
    }
    "tool_result" -> {
      use call_id <- decode.field("call_id", decode.string)
      use content <- decode.field("content", decode.string)
      use image <- decode.optional_field(
        "image",
        None,
        decode.map(image_name(), Some),
      )
      decode.success(Said(ToolResult(call_id:, content:, image:)))
    }
    "started" -> call_id() |> decode.map(CallStarted)
    "held" -> call_id() |> decode.map(CallHeld)
    "summary" -> {
      use through <- decode.field("through", decode.int)
      use summary <- decode.field("text", decode.string)
      decode.success(Compacted(Summarized(through:, summary:)))
    }
    _ -> decode.failure(CallHeld(""), "a known kind of event")
  }
}

fn text() -> Decoder(String) {
  decode.at(["text"], decode.string)
}

/// Whether the turn has the image is asked when a model request needs it.
fn image_name() -> Decoder(String) {
  use name <- decode.then(decode.string)
  case images.is_name(name) {
    True -> decode.success(name)
    False -> decode.failure("", "the name of an image")
  }
}

fn call_id() -> Decoder(String) {
  decode.at(["call_id"], decode.string)
}

fn call_decoder() -> Decoder(ToolCall) {
  use id <- decode.field("id", decode.string)
  use name <- decode.field("name", decode.string)
  use arguments <- decode.field("arguments", decode.string)
  decode.success(ToolCall(id:, name:, arguments:))
}

/// What the model may do with one result. It gives the event to record.
pub fn edit_decoder() -> Decoder(Event) {
  use result <- decode.field("result", decode.int)
  use action <- decode.field("action", decode.string)
  case action {
    "remove" -> decode.success(Compacted(history.ResultRemoved(result:)))
    "shorten" -> {
      use bytes <- decode.field("bytes", decode.int)
      decode.success(Compacted(history.ResultShortened(result:, bytes:)))
    }
    "retell" -> {
      use text <- decode.field("text", decode.string)
      decode.success(Compacted(history.ResultRetold(result:, text:)))
    }
    _ -> decode.failure(CallHeld(""), "remove, shorten or retell")
  }
}

type Listing {
  Listing(calls: List(ToolCall), results: List(#(Int, ToolCall, Int)))
}

/// One tool result: its number, its call and its full size. A result under a
/// summary can be read but no longer edited.
pub type Listed {
  Listed(result: Int, call: ToolCall, bytes: Int, in_summary: Bool)
}

pub fn results(listed: List(Listed)) -> Json {
  json.array(listed, fn(result) {
    json.object([
      #("result", json.int(result.result)),
      #("tool", json.string(result.call.name)),
      #("arguments", json.string(result.call.arguments)),
      #("bytes", json.int(result.bytes)),
      #("in_summary", json.bool(result.in_summary)),
    ])
  })
}

/// Every tool result of the turn.
pub fn listed(events: List(Recorded)) -> List(Listed) {
  let covered =
    list.fold(events, 0, fn(covered, recorded) {
      case recorded.event {
        Compacted(Summarized(through:, ..)) -> through
        Compacted(history.ResultRemoved(..))
        | Compacted(history.ResultShortened(..))
        | Compacted(history.ResultRetold(..))
        | Said(_)
        | CallStarted(_)
        | CallHeld(_) -> covered
      }
    })
  let listing =
    list.fold(events, Listing([], []), fn(listing, recorded) {
      case recorded.event {
        Said(ModelReply(tool_calls:, ..)) ->
          Listing(..listing, calls: tool_calls)
        Said(ToolResult(call_id:, content:, ..)) ->
          case list.find(listing.calls, fn(call) { call.id == call_id }) {
            Ok(call) ->
              Listing(..listing, results: [
                #(
                  recorded.sequence,
                  call,
                  bit_array.byte_size(<<content:utf8>>),
                ),
                ..listing.results
              ])
            Error(Nil) -> listing
          }
        Said(System(_))
        | Said(User(_))
        | Compacted(_)
        | CallStarted(_)
        | CallHeld(_) -> listing
      }
    })
  list.reverse(listing.results)
  |> list.map(fn(result) {
    let #(sequence, call, bytes) = result
    Listed(sequence, call, bytes, sequence <= covered)
  })
}
