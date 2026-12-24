//// The body of a request to an OpenAI-compatible endpoint. Pure. The bytes of
//// an image appear here and nowhere before.

import gleam/bit_array
import gleam/dict.{type Dict}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import models/input
import models/ports.{type Image}

/// Characters of the name of an image that its label shows. The text of the
/// tool result shows them too.
const label_characters = 12

/// The request brings no image of a name that its input has.
pub type MissingImage {
  MissingImage(name: String)
}

/// A stream is asked for only when somebody watches the text.
pub fn encode(
  wanted: ports.Request,
  asked: input.Input,
) -> Result(String, MissingImage) {
  use messages <- result.map(messages(asked.messages, wanted.images))
  let fields = [
    #("model", json.string(wanted.route)),
    #("max_tokens", json.int(wanted.max_output_tokens)),
    #("messages", json.preprocessed_array(messages)),
  ]
  // Providers refuse an empty list of tools.
  let tools = case asked.tools {
    [] -> []
    tools -> [#("tools", json.array(tools, tool_json))]
  }
  let stream = case wanted.show {
    None -> []
    // Without the option a stream carries no token counts.
    Some(_) -> [
      #("stream", json.bool(True)),
      #("stream_options", json.object([#("include_usage", json.bool(True))])),
    ]
  }
  json.object(list.flatten([fields, tools, stream])) |> json.to_string
}

/// Most servers take no image in a tool message, and all results of a reply
/// have to follow it directly. So the images come in one user message behind
/// the last of these results.
fn messages(
  asked: List(input.Message),
  images: Dict(String, Image),
) -> Result(List(Json), MissingImage) {
  let #(results, rest) =
    list.split_while(asked, fn(message) {
      case message {
        input.ToolResult(..) -> True
        input.Text(..) | input.Assistant(..) -> False
      }
    })
  use shown <- result.try(
    input.images(input.Input(messages: results, tools: []))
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
  let done = list.append(list.map(results, message_json), shown)
  case rest {
    [] -> Ok(done)
    [message, ..rest] -> {
      use rest <- result.map(messages(rest, images))
      list.append(done, [message_json(message), ..rest])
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

fn message_json(message: input.Message) -> Json {
  case message {
    input.Text(role:, content:) ->
      json.object([
        #("role", json.string(role)),
        #("content", json.string(content)),
      ])
    input.Assistant(content:, reasoning:, calls:) -> {
      let calls = case calls {
        [] -> []
        _ -> [#("tool_calls", json.array(calls, call_json))]
      }
      // A model that did not think may not know the field.
      let rest = case reasoning {
        "" -> calls
        _ -> [#("reasoning_content", json.string(reasoning)), ..calls]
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
