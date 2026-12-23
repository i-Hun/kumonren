//// How an event looks in the database: a kind and a JSON text.

import gleam/dynamic/decode.{type Decoder}
import gleam/json.{type Json}
import gleam/result
import history/domain.{
  type Event, type ToolCall, CallHeld, CallStarted, Compacted, ModelReply,
  ResultRemoved, ResultRetold, ResultShortened, Said, Summarized, System,
  ToolCall, ToolResult, User,
}

pub fn encode(event: Event) -> #(String, String) {
  let #(kind, fields) = case event {
    Said(System(text)) -> #("system", [#("text", json.string(text))])
    Said(User(text)) -> #("user", [#("text", json.string(text))])
    Said(ModelReply(text:, reasoning:, tool_calls:)) -> #("model_reply", [
      #("text", json.string(text)),
      #("reasoning", json.string(reasoning)),
      #("tool_calls", json.array(tool_calls, tool_call_json)),
    ])
    Said(ToolResult(call_id:, content:)) -> #("tool_result", [
      #("call_id", json.string(call_id)),
      #("content", json.string(content)),
    ])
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
  #(kind, json.to_string(json.object(fields)))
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

/// An error means a defect: only `encode` writes these rows.
pub fn decode(kind: String, body: String) -> Result(Event, Nil) {
  use decoder <- result.try(case kind {
    "system" -> Ok(text() |> decode.map(fn(text) { Said(System(text)) }))
    "user" -> Ok(text() |> decode.map(fn(text) { Said(User(text)) }))
    "model_reply" -> Ok(reply())
    "tool_result" -> Ok(tool_result())
    "checkpoint" -> Ok(change())
    "call_started" -> Ok(call_id() |> decode.map(CallStarted))
    "call_held" -> Ok(call_id() |> decode.map(CallHeld))
    _ -> Error(Nil)
  })
  json.parse(body, decoder) |> result.replace_error(Nil)
}

fn text() -> Decoder(String) {
  decode.at(["text"], decode.string)
}

fn call_id() -> Decoder(String) {
  decode.at(["call_id"], decode.string)
}

fn reply() -> Decoder(Event) {
  let call = {
    use id <- decode.field("id", decode.string)
    use name <- decode.field("name", decode.string)
    use arguments <- decode.field("arguments", decode.string)
    decode.success(ToolCall(id:, name:, arguments:))
  }
  use text <- decode.field("text", decode.string)
  // Rows written before the reasoning was kept have none.
  use reasoning <- decode.optional_field("reasoning", "", decode.string)
  use tool_calls <- decode.field("tool_calls", decode.list(call))
  decode.success(Said(ModelReply(text:, reasoning:, tool_calls:)))
}

fn tool_result() -> Decoder(Event) {
  use call_id <- decode.field("call_id", decode.string)
  use content <- decode.field("content", decode.string)
  decode.success(Said(ToolResult(call_id:, content:)))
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
