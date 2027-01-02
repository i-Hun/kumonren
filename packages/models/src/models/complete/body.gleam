//// The body of a request to an OpenAI-compatible endpoint. Pure. The bytes of
//// an image appear here and nowhere before.

import gleam/bit_array
import gleam/dict.{type Dict}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None}
import gleam/result
import gleam/string
import models/complete/kept
import models/input
import models/ports.{type Image}

/// Characters of the name of an image that its label shows. The text of the
/// tool result shows them too.
const label_characters = 12

/// The request brings no image of a name that its input has.
pub type MissingImage {
  MissingImage(name: String)
}

/// The images of this input, each there.
pub fn images(
  asked: input.Input,
  given: Dict(String, Image),
) -> Result(Dict(String, Image), MissingImage) {
  list.try_map(input.images(asked), fn(name) {
    dict.get(given, name)
    |> result.map(fn(image) { #(name, image) })
    |> result.replace_error(MissingImage(name:))
  })
  |> result.map(dict.from_list)
}

/// A stream is asked for when somebody watches the text. `plan` is a model paid
/// by the plan of a person: it takes no `system` message, only their
/// text as `instructions`, and answers with a stream alone. `more` is of the gateway.
pub fn encode(
  wanted: ports.Request,
  asked: input.Input,
  effort effort: String,
  plan plan: Bool,
  more more: List(#(String, Json)),
) -> Result(String, MissingImage) {
  // A plan takes no cache markers.
  let marked = case wanted.cache_hints && !plan {
    // An appended handoff must not move an existing cache marker.
    True -> marks(input.prefix_messages(wanted.input))
    False -> []
  }
  let #(instructions, chat) = case plan {
    True -> apart(asked.messages)
    False -> #([], asked.messages)
  }
  use messages <- result.map(messages(
    list.index_map(chat, fn(message, index) {
      #(message, list.contains(marked, index))
    }),
    wanted.images,
  ))
  let fields = [
    #("model", json.string(wanted.route)),
    #("max_tokens", json.int(wanted.max_output_tokens)),
  ]
  // Thinking is part of `max_tokens`, so it raises no bound of the price.
  let thinking = case effort {
    "" -> []
    _ -> [#("reasoning_effort", json.string(effort))]
  }
  // Providers refuse an empty list of tools.
  let tools = case asked.tools {
    [] -> []
    tools -> [#("tools", json.array(tools, tool_json))]
  }
  let stream = case wanted.show, plan {
    None, False -> []
    // Without the option a stream carries no token counts.
    _, _ -> [
      #("stream", json.bool(True)),
      #("stream_options", json.object([#("include_usage", json.bool(True))])),
    ]
  }
  let instructions = case instructions {
    [] -> []
    texts -> [#("instructions", json.string(string.join(texts, "\n\n")))]
  }
  // The messages come last but for the options of the stream: two requests of
  // a turn then start with the same bytes up to what the second one adds.
  let history = [#("messages", json.preprocessed_array(messages))]
  json.object(
    list.flatten([fields, more, thinking, tools, instructions, history, stream]),
  )
  |> json.to_string
}

/// The texts of the `system` messages, in their order, and the other messages.
fn apart(asked: List(input.Message)) -> #(List(String), List(input.Message)) {
  let #(texts, others) =
    list.fold(asked, #([], []), fn(found, message) {
      let #(texts, others) = found
      case message {
        input.Text(role: "system", content:) -> #([content, ..texts], others)
        input.Text(..) | input.Assistant(..) | input.ToolResult(..) -> #(texts, [
          message,
          ..others
        ])
      }
    })
  #(list.reverse(texts), list.reverse(others))
}

/// Where the cached prefix ends: the last system message, which covers the
/// tools and the instructions, and the last tool result, which covers the steps
/// of the turn. What stands behind it, such as the status line of the hub,
/// changes with every request and is not worth writing. Without a tool result
/// the last message ends the prefix.
pub fn marks(asked: List(input.Message)) -> List(Int) {
  let indexed = list.index_map(asked, fn(message, index) { #(message, index) })
  let last = fn(wanted: fn(input.Message) -> Bool) {
    list.fold(indexed, Error(Nil), fn(found, pair) {
      case wanted(pair.0) {
        True -> Ok(pair.1)
        False -> found
      }
    })
  }
  let instructions =
    last(fn(message) {
      case message {
        input.Text(role:, ..) -> role == "system"
        input.Assistant(..) | input.ToolResult(..) -> False
      }
    })
  let end =
    last(fn(message) {
      case message {
        input.ToolResult(..) -> True
        input.Text(..) | input.Assistant(..) -> False
      }
    })
    |> result.lazy_or(fn() { last(fn(_) { True }) })
  result.values([instructions, end])
}

/// Most servers take no image in a tool message, and all results of a reply
/// have to follow it directly. So the images come in one user message behind
/// the last of these results.
fn messages(
  asked: List(#(input.Message, Bool)),
  images: Dict(String, Image),
) -> Result(List(Json), MissingImage) {
  let #(results, rest) =
    list.split_while(asked, fn(pair) {
      case pair.0 {
        input.ToolResult(..) -> True
        input.Text(..) | input.Assistant(..) -> False
      }
    })
  use shown <- result.try(
    input.images(
      input.Input(messages: list.map(results, fn(pair) { pair.0 }), tools: []),
    )
    |> list.try_map(fn(name) {
      dict.get(images, name)
      |> result.map(image_parts(name, _))
      |> result.replace_error(MissingImage(name:))
    }),
  )
  let shown = case shown {
    [] -> []
    _ -> [
      json.object([
        #("role", json.string("user")),
        #("content", json.preprocessed_array(list.flatten(shown))),
      ]),
    ]
  }
  let done =
    list.append(
      list.map(results, fn(pair) { message_json(pair.0, pair.1) }),
      shown,
    )
  case rest {
    [] -> Ok(done)
    [#(message, marked), ..rest] -> {
      use rest <- result.map(messages(rest, images))
      list.append(done, [message_json(message, marked), ..rest])
    }
  }
}

fn image_parts(name: String, image: Image) -> List(Json) {
  let label = "Image " <> string.slice(name, 0, label_characters)
  let url =
    "data:"
    <> image.media_type
    <> ";base64,"
    <> bit_array.base64_encode(image.content, True)
  [
    json.object([
      #("type", json.string("text")),
      #("text", json.string(label)),
    ]),
    json.object([
      #("type", json.string("image_url")),
      #("image_url", json.object([#("url", json.string(url))])),
    ]),
  ]
}

/// The mark stands beside the content, which keeps its bytes; LiteLLM moves it
/// to where the provider wants it.
fn message_json(message: input.Message, marked: Bool) -> Json {
  let mark = case marked {
    True -> [
      #("cache_control", json.object([#("type", json.string("ephemeral"))])),
    ]
    False -> []
  }
  case message {
    input.Text(role:, content:) ->
      json.object([
        #("role", json.string(role)),
        #("content", json.string(content)),
        ..mark
      ])
    input.Assistant(content:, reasoning:, calls:) -> {
      let calls = case calls {
        [] -> mark
        _ -> [#("tool_calls", json.array(calls, call_json)), ..mark]
      }
      // A model that did not think may not know the field, and what another
      // format keeps of its reasoning is of no use here.
      let rest = case reasoning == "" || kept.is_kept(reasoning) {
        True -> calls
        False -> [#("reasoning_content", json.string(reasoning)), ..calls]
      }
      json.object([
        #("role", json.string("assistant")),
        #("content", json.string(content)),
        ..rest
      ])
    }
    input.ToolResult(call_id:, content:, ..) ->
      json.object([
        #("role", json.string("tool")),
        #("tool_call_id", json.string(call_id)),
        #("content", json.string(content)),
        ..mark
      ])
  }
}

fn call_json(call: input.ToolCall) -> Json {
  let function = [
    #("name", json.string(input.wire_name(call.name))),
    #("arguments", json.string(call.arguments)),
  ]
  json.object([
    #("id", json.string(call.id)),
    #("type", json.string("function")),
    #("function", json.object(function)),
  ])
}

fn tool_json(tool: input.Tool) -> Json {
  let function = [
    #("name", json.string(input.wire_name(tool.name))),
    #("description", json.string(tool.description)),
    #("parameters", tool.parameters),
  ]
  json.object([
    #("type", json.string("function")),
    #("function", json.object(function)),
  ])
}
