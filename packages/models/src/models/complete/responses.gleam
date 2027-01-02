//// Requests in the format of the Responses API of OpenAI. Pure.
//// `models/complete/responses_events` reads the replies.

import gleam/bit_array
import gleam/dict.{type Dict}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option}
import gleam/result
import gleam/string
import models/complete/body
import models/complete/kept.{type Piece, Called, Replied, Returned, Said}
import models/complete/native.{type Format, Encoded, Format}
import models/complete/reply
import models/complete/responses_events.{type Events}
import models/domain
import models/input
import models/ports.{type Image}

const efforts = ["none", "minimal", "low", "medium", "high", "xhigh", "max"]

pub fn format() -> Format(Events) {
  Format(
    path: "/responses",
    headers: fn(key) { [#("authorization", "Bearer " <> key)] },
    efforts: list.map(efforts, fn(word) { #(word, word) }),
    encode:,
    reader: responses_events.new(),
    take: responses_events.take,
    model: responses_events.model,
    ended: responses_events.ended,
    too_long: reply.context_refusal,
  )
}

/// The provider keeps nothing of the conversation: it gets its own reasoning
/// back encrypted. Its cache needs no marks, but older models find it sooner
/// with a key that requests with the same beginning have in common.
fn encode(
  wanted: ports.Request,
  asked: input.Input,
  effort: String,
  who: String,
) -> Result(native.Encoded, body.MissingImage) {
  use images <- result.map(body.images(asked, wanted.images))
  let #(system, messages) = kept.apart(asked.messages)
  let tools = list.map(asked.tools, tool_json)
  let start =
    json.to_string(json.array([who, ..system], json.string))
    <> json.to_string(json.preprocessed_array(tools))
  let #(placed, before) = kept.pieces(messages, start, piece_json(_, images))
  let fields = [
    #("model", json.string(wanted.route)),
    #("max_output_tokens", json.int(wanted.max_output_tokens)),
    #("stream", json.bool(True)),
    #("store", json.bool(False)),
    #(
      "prompt_cache_key",
      json.string(string.slice(domain.digest(start), 0, 32)),
    ),
  ]
  let reasoning = case effort {
    "" -> []
    _ -> [
      #("reasoning", json.object([#("effort", json.string(effort))])),
    ]
  }
  let tools = case tools {
    [] -> []
    _ -> [#("tools", json.preprocessed_array(tools))]
  }
  let system = case system {
    [] -> []
    _ -> [#("instructions", json.string(string.join(system, "\n\n")))]
  }
  let pieces = list.map(placed, fn(one) { one.shown })
  let input = [#("input", json.preprocessed_array(pieces))]
  let body =
    list.flatten([fields, reasoning, tools, system, input])
    |> json.object
    |> json.to_string
  Encoded(body:, before:)
}

/// Without `strict` the provider would try to hold the model to a schema that
/// was not written for it.
fn tool_json(tool: input.Tool) -> Json {
  kind("function", [
    #("name", json.string(input.wire_name(tool.name))),
    #("description", json.string(tool.description)),
    #("parameters", tool.parameters),
    #("strict", json.bool(False)),
  ])
}

fn piece_json(piece: Piece, images: Dict(String, Image)) -> Json {
  case piece {
    Said(text:) -> message_json("user", text, [])
    Replied(kept.Wrote(text:, phase: "")) -> message_json("assistant", text, [])
    Replied(kept.Wrote(text:, phase:)) ->
      message_json("assistant", text, [#("phase", json.string(phase))])
    Replied(kept.Thought(block:)) -> block
    Replied(Called(call)) ->
      kind("function_call", [
        #("call_id", json.string(kept.call_id(call.id))),
        #("name", json.string(input.wire_name(call.name))),
        #("arguments", json.string(call.arguments)),
      ])
    Returned(call_id:, content:, image:) ->
      kind("function_call_output", [
        #("call_id", json.string(kept.call_id(call_id))),
        #("output", output_json(content, image, images)),
      ])
  }
}

fn output_json(
  content: String,
  image: Option(String),
  images: Dict(String, Image),
) -> Json {
  case option.to_result(image, Nil) |> result.try(dict.get(images, _)) {
    Error(Nil) -> json.string(content)
    Ok(image) -> {
      let url =
        "data:"
        <> image.media_type
        <> ";base64,"
        <> bit_array.base64_encode(image.content, True)
      json.preprocessed_array([
        kind("input_text", [#("text", json.string(content))]),
        kind("input_image", [#("image_url", json.string(url))]),
      ])
    }
  }
}

fn message_json(
  role: String,
  text: String,
  more: List(#(String, Json)),
) -> Json {
  json.object([
    #("role", json.string(role)),
    #("content", json.string(text)),
    ..more
  ])
}

fn kind(name: String, fields: List(#(String, Json))) -> Json {
  json.object([#("type", json.string(name)), ..fields])
}
