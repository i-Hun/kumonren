//// What a paid request may hold: chat messages with text and the declared
//// tools. Pure. A tool result may name an image of the turn; its bytes are not
//// here, so the price counts it apart. Everything else is refused before money
//// is reserved: a field such as `n` or `model` would change what is bought.

import gleam/bool
import gleam/dict
import gleam/dynamic/decode.{type Decoder}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

const name_limit = 64

const name_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_."

/// The messages in their order and the tools that the model may call.
pub type Input {
  Input(messages: List(Message), tools: List(Tool))
}

/// An input that `parse` accepted, with the text that it came in: that text is
/// what the price and the digest count.
pub opaque type Checked {
  Checked(text: String, content: Input, prefix_messages: Int)
}

/// One message of the chat.
pub type Message {
  /// A `system` or `user` message.
  Text(role: String, content: String)
  /// `reasoning` is what the model thought before it answered, "" when it did
  /// not say.
  Assistant(content: String, reasoning: String, calls: List(ToolCall))
  /// `image` is the name of the image that the result shows.
  ToolResult(call_id: String, content: String, image: Option(String))
}

/// A call that the model made. `arguments` is the text as the model wrote it.
pub type ToolCall {
  ToolCall(id: String, name: String, arguments: String)
}

/// A declared tool. `parameters` is its JSON schema.
pub type Tool {
  Tool(name: String, description: String, parameters: Json)
}

/// Providers allow no dot in the name of a tool.
pub fn wire_name(name: String) -> String {
  string.replace(name, ".", "_")
}

/// Why nothing may be bought with a text.
pub type InvalidInput {
  /// Other fields or kinds of messages than ours, or no JSON at all.
  UnreadableInput(json.DecodeError)
  InvalidToolName(name: String)
  /// Two declared tools have one name on the wire.
  ToolsNotApart
  RepeatedImage
}

/// Refuses every field that it does not know, because it could change what is
/// bought.
pub fn parse(text: String) -> Result(Checked, InvalidInput) {
  use input <- result.try(
    json.parse(from: text, using: input_decoder())
    |> result.map_error(UnreadableInput),
  )
  use Nil <- result.map(check(input))
  Checked(text:, content: input, prefix_messages: 0)
}

/// Keep cache marks within the original messages of an extended request.
pub fn with_prefix(checked: Checked, count: Int) -> Checked {
  Checked(..checked, prefix_messages: count)
}

/// The messages used to place cache marks, all of them by default.
pub fn prefix_messages(checked: Checked) -> List(Message) {
  case checked.prefix_messages {
    0 -> checked.content.messages
    count -> list.take(checked.content.messages, count)
  }
}

/// The text that came in, byte for byte.
pub fn text(checked: Checked) -> String {
  checked.text
}

/// What the text says.
pub fn content(checked: Checked) -> Input {
  checked.content
}

/// The names of the images in their order.
pub fn images(input: Input) -> List(String) {
  list.filter_map(input.messages, fn(message) {
    case message {
      ToolResult(image: Some(name), ..) -> Ok(name)
      ToolResult(image: None, ..) | Text(..) | Assistant(..) -> Error(Nil)
    }
  })
}

/// Tool names must be usable on the wire and stay apart there. An image comes
/// once: a short input could otherwise ask for a request of any size.
fn check(input: Input) -> Result(Nil, InvalidInput) {
  let declared = list.map(input.tools, fn(tool) { tool.name })
  let wire = list.map(declared, wire_name)
  let apart = list.length(list.unique(wire)) == list.length(wire)
  let images = images(input)
  let once = list.unique(images) == images
  use <- bool.guard(!apart, Error(ToolsNotApart))
  use <- bool.guard(!once, Error(RepeatedImage))
  use name <- list.try_each(declared)
  case is_name(name) {
    True -> Ok(Nil)
    False -> Error(InvalidToolName(name:))
  }
}

/// The name of a past call as the providers take it. The model wrote it and may
/// have written anything: a request is not refused for what is already done.
fn past_name(name: String) -> String {
  let kept =
    string.to_graphemes(name)
    |> list.take(name_limit)
    |> list.map(fn(character) {
      case string.contains(name_characters, character) {
        True -> character
        False -> "_"
      }
    })
    |> string.concat
  case kept {
    "" -> "unknown"
    _ -> kept
  }
}

fn is_name(name: String) -> Bool {
  let characters = string.to_graphemes(name)
  let length = list.length(characters)
  length > 0
  && length <= name_limit
  && list.all(characters, string.contains(name_characters, _))
}

/// An object with no other keys than these.
fn only(keys: List(String), zero: a, then decoder: Decoder(a)) -> Decoder(a) {
  use fields <- decode.then(decode.dict(decode.string, decode.dynamic))
  case list.all(dict.keys(fields), list.contains(keys, _)) {
    True -> decoder
    False -> decode.failure(zero, "no other fields")
  }
}

fn input_decoder() -> Decoder(Input) {
  only(["messages", "tools"], Input([], []), {
    use messages <- decode.field("messages", decode.list(message_decoder()))
    use tools <- decode.optional_field("tools", [], decode.list(tool_decoder()))
    decode.success(Input(messages:, tools:))
  })
}

fn message_decoder() -> Decoder(Message) {
  use role <- decode.field("role", decode.string)
  case role {
    "system" | "user" ->
      only(["role", "content"], Text(role, ""), {
        use content <- decode.field("content", decode.string)
        decode.success(Text(role:, content:))
      })
    "assistant" ->
      only(
        ["role", "content", "reasoning_content", "tool_calls"],
        Text(role, ""),
        {
          use content <- decode.field("content", decode.string)
          use reasoning <- decode.optional_field(
            "reasoning_content",
            "",
            decode.string,
          )
          use calls <- decode.optional_field(
            "tool_calls",
            [],
            decode.list(call_decoder()),
          )
          decode.success(Assistant(content:, reasoning:, calls:))
        },
      )
    "tool" ->
      only(["role", "tool_call_id", "content", "image"], Text(role, ""), {
        use call_id <- decode.field("tool_call_id", decode.string)
        use content <- decode.field("content", decode.string)
        use image <- decode.optional_field(
          "image",
          None,
          decode.map(decode.string, Some),
        )
        decode.success(ToolResult(call_id:, content:, image:))
      })
    _ -> decode.failure(Text("", ""), "a known role")
  }
}

fn call_decoder() -> Decoder(ToolCall) {
  only(["id", "type", "function"], ToolCall("", "", ""), {
    use id <- decode.field("id", decode.string)
    use kind <- decode.field("type", decode.string)
    use #(name, arguments) <- decode.field("function", {
      only(["name", "arguments"], #("", ""), {
        use name <- decode.field("name", decode.string)
        use arguments <- decode.field("arguments", decode.string)
        decode.success(#(name, arguments))
      })
    })
    case kind {
      "function" ->
        decode.success(ToolCall(id:, name: past_name(name), arguments:))
      _ -> decode.failure(ToolCall("", "", ""), "a function call")
    }
  })
}

fn tool_decoder() -> Decoder(Tool) {
  let zero = Tool("", "", json.null())
  only(["type", "function"], zero, {
    use kind <- decode.field("type", decode.string)
    use tool <- decode.field("function", {
      only(["name", "description", "parameters"], zero, {
        use name <- decode.field("name", decode.string)
        use description <- decode.field("description", decode.string)
        use parameters <- decode.field("parameters", tree_decoder())
        decode.success(Tool(name:, description:, parameters:))
      })
    })
    case kind {
      "function" -> decode.success(tool)
      _ -> decode.failure(zero, "a function tool")
    }
  })
}

/// Any JSON, such as the schema of a tool, written again as it was read but
/// for the order of its keys.
pub fn tree_decoder() -> Decoder(Json) {
  use <- decode.recursive
  let value =
    decode.one_of(decode.string |> decode.map(json.string), [
      decode.int |> decode.map(json.int),
      decode.float |> decode.map(json.float),
      decode.bool |> decode.map(json.bool),
      decode.list(tree_decoder()) |> decode.map(json.preprocessed_array),
      decode.dict(decode.string, tree_decoder())
        |> decode.map(fn(fields) { json.object(dict.to_list(fields)) }),
    ])
  use found <- decode.map(decode.optional(value))
  case found {
    Some(found) -> found
    None -> json.null()
  }
}
