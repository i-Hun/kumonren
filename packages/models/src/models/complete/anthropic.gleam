//// Requests in the format of the Messages API of Anthropic. Pure.
//// `models/complete/anthropic_events` reads the replies.

import gleam/bit_array
import gleam/bool
import gleam/dict.{type Dict}
import gleam/dynamic/decode
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import models/complete/anthropic_events.{type Events}
import models/complete/body
import models/complete/kept.{type Piece, Called, Replied, Returned, Said}
import models/complete/native.{type Format, Encoded, Format}
import models/input
import models/ports.{type Image}

/// The requests and replies of this version have the fields used here.
const version = "2026-10-21"

/// The lowest word stands for the one that other providers have below it, and
/// without any thinking for `none`.
const efforts = [
  #("none", "none"),
  #("minimal", "low"),
  #("low", "low"),
  #("medium", "medium"),
  #("high", "high"),
  #("xhigh", "xhigh"),
  #("max", "max"),
]

/// These think only with a number of tokens and refuse the word, so they get
/// none and do not think.
const without_effort = [
  "claude-3", "claude-opus-4-0", "claude-opus-4-1", "claude-opus-4-2025",
  "claude-opus-4-5", "claude-sonnet-4-0", "claude-sonnet-4-2025",
  "claude-sonnet-4-5", "claude-haiku-4-5",
]

pub fn format() -> Format(Events) {
  Format(
    path: "/messages",
    headers: fn(key) { [#("x-api-key", key), #("anthropic-version", version)] },
    efforts:,
    encode:,
    reader: anthropic_events.new(),
    take: anthropic_events.take,
    model: anthropic_events.model,
    ended: anthropic_events.ended,
    too_long: anthropic_events.too_long,
  )
}

/// The tools, the system prompt and the messages stand in this order for the
/// cache of the provider too. What changes from request to request, such as the
/// limit of the reply, is not among what it compares.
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
  let marked = case wanted.cache_hints {
    True -> body.marks(input.prefix_messages(wanted.input))
    False -> []
  }
  let wordless = list.any(without_effort, string.starts_with(wanted.route, _))
  let config = fn(effort) {
    #("output_config", json.object([#("effort", json.string(effort))]))
  }
  let thinking = case effort {
    _ if wordless -> []
    "" -> []
    "none" -> [config("low")]
    _ -> [#("thinking", kind("adaptive", [])), config(effort)]
  }
  let system = case list.reverse(system) {
    [] -> []
    [last, ..rest] -> [
      #(
        "system",
        [
          text_json(last, wanted.cache_hints),
          ..list.map(rest, text_json(_, False))
        ]
          |> list.reverse
          |> json.preprocessed_array,
      ),
    ]
  }
  let tools = case tools {
    [] -> []
    _ -> [#("tools", json.preprocessed_array(tools))]
  }
  let fields = [
    #("model", json.string(wanted.route)),
    #("max_tokens", json.int(wanted.max_output_tokens)),
    #("stream", json.bool(True)),
  ]
  let messages = [#("messages", messages_json(placed, marked, images))]
  let body =
    list.flatten([fields, thinking, tools, system, messages])
    |> json.object
    |> json.to_string
  Encoded(body:, before:)
}

/// One schema that is refused here would make every request fail.
fn tool_json(tool: input.Tool) -> Json {
  let #(schema, told) = schema(tool.parameters)
  let description = case tool.description <> told {
    "" -> []
    text -> [#("description", json.string(text))]
  }
  json.object([
    #("name", json.string(input.wire_name(tool.name))),
    #("input_schema", schema),
    ..description
  ])
}

/// The schema of an object, which has no choice at its top: that one is told in
/// words.
fn schema(parameters: Json) -> #(Json, String) {
  let choices = ["allOf", "anyOf", "oneOf"]
  let fields =
    json.to_string(parameters)
    |> json.parse(decode.dict(decode.string, input.tree_decoder()))
    |> result.unwrap(dict.new())
  let taken = dict.take(fields, choices)
  use <- bool.guard(dict.is_empty(taken) && dict.has_key(fields, "type"), #(
    parameters,
    "",
  ))
  let schema =
    dict.drop(fields, choices)
    |> dict.insert("type", json.string("object"))
    |> dict.to_list
    |> json.object
  let told = case dict.to_list(taken) {
    [] -> ""
    taken ->
      " The arguments must also fit " <> json.to_string(json.object(taken))
  }
  #(schema, told)
}

/// Everything between two replies is one message of the user, and a
/// conversation begins with one.
fn messages_json(
  placed: List(kept.Placed),
  marked: List(Int),
  images: Dict(String, Image),
) -> Json {
  let role = fn(one: kept.Placed) {
    case one.piece {
      Replied(_) -> "assistant"
      Said(_) | Returned(..) -> "user"
    }
  }
  let messages =
    last_marked(placed, marked, images)
    |> list.chunk(role)
    |> list.filter_map(fn(chunk) {
      use first <- result.map(list.first(chunk))
      message_json(role(first), list.map(chunk, fn(one) { one.shown }))
    })
  case list.first(placed) |> result.map(role) {
    Ok("assistant") -> [
      message_json("user", [text_json("The conversation goes on.", False)]),
      ..messages
    ]
    _ -> messages
  }
  |> json.preprocessed_array
}

fn message_json(role: String, content: List(Json)) -> Json {
  json.object([
    #("role", json.string(role)),
    #("content", json.preprocessed_array(content)),
  ])
}

/// The cached prefix ends with the last piece of a marked message.
fn last_marked(
  placed: List(kept.Placed),
  marked: List(Int),
  images: Dict(String, Image),
) -> List(kept.Placed) {
  use one <- list.map(placed)
  case list.contains(marked, one.message), one.piece {
    True, Said(text:) -> kept.Placed(..one, shown: text_json(text, True))
    True, Returned(..) ->
      kept.Placed(..one, shown: returned_json(one.piece, images, True))
    // Neither marks a reply, and a block of reasoning takes no mark.
    True, Replied(_)
    | False, Said(_)
    | False, Returned(..)
    | False, Replied(_)
    -> one
  }
}

fn piece_json(piece: Piece, images: Dict(String, Image)) -> Json {
  case piece {
    Said(text:) -> text_json(text, False)
    Returned(..) -> returned_json(piece, images, False)
    Replied(kept.Thought(block:)) -> block
    Replied(kept.Wrote(text:, ..)) -> text_json(text, False)
    Replied(Called(call)) ->
      kind("tool_use", [
        #("id", json.string(kept.call_id(call.id))),
        #("name", json.string(input.wire_name(call.name))),
        #("input", arguments_json(call.arguments)),
      ])
  }
}

fn returned_json(
  piece: Piece,
  images: Dict(String, Image),
  marked: Bool,
) -> Json {
  case piece {
    Returned(call_id:, content:, image:) -> {
      let text = case string.trim(content) {
        "" -> []
        _ -> [text_json(content, False)]
      }
      let image =
        option.to_result(image, Nil)
        |> result.try(dict.get(images, _))
        |> result.map(image_json)
        |> option.from_result
      let content = case text, image {
        [], None -> []
        _, None -> [#("content", json.string(content))]
        _, Some(image) -> [
          #("content", json.preprocessed_array(list.append(text, [image]))),
        ]
      }
      let fields = [
        #("tool_use_id", json.string(kept.call_id(call_id))),
        ..content
      ]
      kind("tool_result", list.append(fields, mark(marked)))
    }
    Said(_) | Replied(_) -> piece_json(piece, images)
  }
}

fn image_json(image: Image) -> Json {
  let source =
    kind("base64", [
      #("media_type", json.string(image.media_type)),
      #("data", json.string(bit_array.base64_encode(image.content, True))),
    ])
  kind("image", [#("source", source)])
}

/// The arguments are an object here. What a model wrote that is none goes back
/// as a text in one: the call was refused and has its result.
fn arguments_json(arguments: String) -> Json {
  let object = {
    use _ <- decode.then(decode.dict(decode.string, decode.dynamic))
    input.tree_decoder()
  }
  case json.parse(arguments, object) {
    Ok(tree) -> tree
    Error(_) if arguments == "" -> json.object([])
    Error(_) -> json.object([#("INVALID_JSON", json.string(arguments))])
  }
}

fn text_json(text: String, marked: Bool) -> Json {
  kind("text", [#("text", json.string(text)), ..mark(marked)])
}

fn mark(marked: Bool) -> List(#(String, Json)) {
  case marked {
    True -> [#("cache_control", kind("ephemeral", []))]
    False -> []
  }
}

fn kind(name: String, fields: List(#(String, Json))) -> Json {
  json.object([#("type", json.string(name)), ..fields])
}
