//// How an event looks in the database: a kind and a JSON text.

import gleam/dynamic/decode.{type Decoder}
import gleam/json.{type Json}
import gleam/option.{type Option, None, Some}
import gleam/result
import history/domain.{
  type Event, type Member, type ToolCall, CallHeld, CallStarted, Compacted,
  Member, ModelReply, ResultRemoved, ResultRetold, ResultShortened, Said,
  Summarized, System, ToolCall, ToolResult, User,
}

/// The kind and the JSON text. `member` puts the event into its batch.
pub fn encode(event: Event, member: Option(Member)) -> #(String, String) {
  let #(kind, fields) = case event {
    Said(System(text)) -> #("system", [#("text", json.string(text))])
    Said(User(text)) -> #("user", [#("text", json.string(text))])
    Said(ModelReply(text:, reasoning:, tool_calls:)) -> #("model_reply", [
      #("text", json.string(text)),
      #("reasoning", json.string(reasoning)),
      #("tool_calls", json.array(tool_calls, tool_call_json)),
    ])
    Said(ToolResult(call_id:, content:, image:)) -> {
      let fields = [
        #("call_id", json.string(call_id)),
        #("content", json.string(content)),
      ]
      case image {
        None -> #("tool_result", fields)
        Some(name) -> #("tool_result", [#("image", json.string(name)), ..fields])
      }
    }
    Compacted(Summarized(through:, summary:)) ->
      checkpoint("summarized", [
        #("through", json.int(through)),
        #("summary", json.string(summary)),
      ])
    Compacted(ResultRemoved(result:)) ->
      checkpoint("result_removed", [#("result", json.int(result))])
    Compacted(ResultShortened(result:, bytes:)) ->
      checkpoint("result_shortened", [
        #("result", json.int(result)),
        #("bytes", json.int(bytes)),
      ])
    Compacted(ResultRetold(result:, text:)) ->
      checkpoint("result_retold", [
        #("result", json.int(result)),
        #("text", json.string(text)),
      ])
    CallStarted(call_id:) -> #("call_started", [
      #("call_id", json.string(call_id)),
    ])
    CallHeld(call_id:) -> #("call_held", [#("call_id", json.string(call_id))])
  }
  let fields = case member {
    None -> fields
    Some(member) -> [#("batch", member_json(member)), ..fields]
  }
  #(kind, json.to_string(json.object(fields)))
}

fn member_json(member: Member) -> Json {
  let fields = [
    #("key", json.string(member.key)),
    #("position", json.int(member.position)),
    #("size", json.int(member.size)),
  ]
  case member.replay {
    None -> json.object(fields)
    Some(replay) -> json.object([#("replay", json.string(replay)), ..fields])
  }
}

fn member() -> Decoder(Member) {
  use key <- decode.field("key", decode.string)
  use position <- decode.field("position", decode.int)
  use size <- decode.field("size", decode.int)
  use replay <- decode.optional_field(
    "replay",
    None,
    decode.map(decode.string, Some),
  )
  decode.success(Member(key:, position:, size:, replay:))
}

fn checkpoint(
  change: String,
  fields: List(#(String, Json)),
) -> #(String, List(#(String, Json))) {
  #("checkpoint", [#("change", json.string(change)), ..fields])
}

fn tool_call_json(call: ToolCall) -> Json {
  json.object([
    #("id", json.string(call.id)),
    #("name", json.string(call.name)),
    #("arguments", json.string(call.arguments)),
  ])
}

/// Why a row is not an event.
pub type Unreadable {
  UnknownKind(kind: String)
  UnreadableBody(json.DecodeError)
}

/// What a row is read for. A replay needs all that the model got.
pub type Purpose {
  Reading
  Replaying
}

/// An error means a defect: only `encode` writes these rows.
pub fn decode(kind: String, body: String) -> Result(Event, Unreadable) {
  use decoder <- result.try(event_decoder(kind, Reading))
  json.parse(body, decoder) |> result.map_error(UnreadableBody)
}

/// The event and its place in a batch. When `Replaying`, a reply without the field
/// `reasoning` is refused.
pub fn stored(
  kind: String,
  body: String,
  purpose: Purpose,
) -> Result(#(Event, Option(Member)), Unreadable) {
  use event <- result.try(event_decoder(kind, purpose))
  let decoder = {
    use batch <- decode.optional_field(
      "batch",
      None,
      decode.map(member(), Some),
    )
    decode.map(event, fn(event) { #(event, batch) })
  }
  json.parse(body, decoder) |> result.map_error(UnreadableBody)
}

fn event_decoder(
  kind: String,
  purpose: Purpose,
) -> Result(Decoder(Event), Unreadable) {
  case kind {
    "system" -> Ok(text() |> decode.map(fn(text) { Said(System(text)) }))
    "user" -> Ok(text() |> decode.map(fn(text) { Said(User(text)) }))
    "model_reply" -> Ok(reply(purpose))
    "tool_result" -> Ok(tool_result())
    "checkpoint" -> Ok(change())
    "call_started" -> Ok(call_id() |> decode.map(CallStarted))
    "call_held" -> Ok(call_id() |> decode.map(CallHeld))
    _ -> Error(UnknownKind(kind:))
  }
}

fn text() -> Decoder(String) {
  decode.at(["text"], decode.string)
}

fn call_id() -> Decoder(String) {
  decode.at(["call_id"], decode.string)
}

fn reply(purpose: Purpose) -> Decoder(Event) {
  let call = {
    use id <- decode.field("id", decode.string)
    use name <- decode.field("name", decode.string)
    use arguments <- decode.field("arguments", decode.string)
    decode.success(ToolCall(id:, name:, arguments:))
  }
  use text <- decode.field("text", decode.string)
  // Old rows without reasoning can still be read, but not replayed.
  let reasoning = case purpose {
    Replaying -> decode.at(["reasoning"], decode.string)
    Reading -> decode.optionally_at(["reasoning"], "", decode.string)
  }
  use reasoning <- decode.then(reasoning)
  use tool_calls <- decode.field("tool_calls", decode.list(call))
  decode.success(Said(ModelReply(text:, reasoning:, tool_calls:)))
}

fn tool_result() -> Decoder(Event) {
  use call_id <- decode.field("call_id", decode.string)
  use content <- decode.field("content", decode.string)
  // Most results show no image, and older rows do not know the field.
  use image <- decode.optional_field(
    "image",
    None,
    decode.map(decode.string, Some),
  )
  decode.success(Said(ToolResult(call_id:, content:, image:)))
}

fn change() -> Decoder(Event) {
  use change <- decode.field("change", decode.string)
  let result_edit = fn(next) { decode.field("result", decode.int, next) }
  case change {
    "summarized" -> {
      use through <- decode.field("through", decode.int)
      use summary <- decode.field("summary", decode.string)
      decode.success(Compacted(Summarized(through:, summary:)))
    }
    "result_removed" -> {
      use result <- result_edit
      decode.success(Compacted(ResultRemoved(result:)))
    }
    "result_shortened" -> {
      use result <- result_edit
      use bytes <- decode.field("bytes", decode.int)
      decode.success(Compacted(ResultShortened(result:, bytes:)))
    }
    "result_retold" -> {
      use result <- result_edit
      use text <- decode.field("text", decode.string)
      decode.success(Compacted(ResultRetold(result:, text:)))
    }
    _ -> decode.failure(Compacted(ResultRemoved(0)), "a known change")
  }
}
