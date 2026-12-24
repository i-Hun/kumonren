//// What a server answered to `tools/call`, as text for the model. Pure.

import gleam/bit_array
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

pub type Reply {
  /// What the tool gave back.
  Answered(text: String)
  /// The hub told the gateway not to send the call.
  Refused(code: String)
  /// The gateway says the same when the server refused the message and when
  /// nobody knows what the server did.
  Failed(message: String)
}

type Part {
  Text(String)
  /// An image or something else that is not text.
  Other(kind: String)
}

/// Bytes that go to the model.
const limit = 20_000

/// The body is JSON, or a stream of events with the answer among them.
pub fn read(body: String) -> Result(Reply, Nil) {
  case json.parse(body, decoder()) {
    Ok(reply) -> Ok(reply)
    Error(_) ->
      string.replace(body, "\r\n", "\n")
      |> string.split("\n\n")
      |> list.find_map(fn(event) {
        string.split(event, "\n")
        |> list.filter_map(fn(line) {
          case line {
            "data:" <> data -> Ok(string.trim_start(data))
            _ -> Error(Nil)
          }
        })
        |> string.join("\n")
        |> json.parse(decoder())
      })
      |> result.replace_error(Nil)
  }
}

/// One of `result` and `error`. A notification has neither.
fn decoder() -> Decoder(Reply) {
  decode.one_of(decode.at(["result"], result_decoder()), [
    decode.at(["error", "message"], decode.string)
    |> decode.map(fn(message) { Failed(cut(message)) }),
  ])
}

fn result_decoder() -> Decoder(Reply) {
  use parts <- decode.optional_field("content", [], decode.list(part_decoder()))
  use failed <- decode.optional_field("isError", False, decode.bool)
  use kind <- decode.optional_field("resultType", "complete", decode.string)
  let text =
    list.map(parts, fn(part) {
      case part {
        Text(text) -> text
        Other(kind:) -> "[" <> kind <> ", not shown]"
      }
    })
    |> string.join("\n")
  decode.success(case kind, failed, text {
    // How a no of the hub begins (`mcp_hub`). A server that says the same gets
    // its own answer read as a no, which harms nobody else.
    "complete", True, "kumoren refused: " <> code -> Refused(cut(code))
    "complete", True, "" -> Answered("the tool failed, without a text")
    "complete", True, _ -> Answered("the tool failed: " <> cut(text))
    "complete", False, "" -> Answered("done, without a text")
    "complete", False, _ -> Answered(cut(text))
    // The server wants something more from us before it does the work.
    _, _, _ -> Answered("the tool needs input that we cannot give")
  })
}

fn part_decoder() -> Decoder(Part) {
  use kind <- decode.field("type", decode.string)
  use text <- decode.optional_field("text", None, text_decoder())
  decode.success(case kind, text {
    "text", Some(text) -> Text(text)
    _, _ -> Other(kind)
  })
}

fn text_decoder() -> Decoder(Option(String)) {
  decode.map(decode.string, Some)
}

/// PostgreSQL stores no zero character.
fn cut(text: String) -> String {
  let text = string.replace(text, "\u{0000}", "")
  let bytes = <<text:utf8>>
  let size = bit_array.byte_size(bytes)
  case size > limit {
    False -> text
    True ->
      prefix(bytes, limit)
      <> "\n[cut: the first "
      <> int.to_string(limit)
      <> " of "
      <> int.to_string(size)
      <> " bytes]"
  }
}

/// A cut inside of a letter goes back to its start.
fn prefix(bytes: BitArray, size: Int) -> String {
  case bit_array.slice(bytes, 0, size) |> result.try(bit_array.to_string) {
    Ok(text) -> text
    Error(Nil) if size > 0 -> prefix(bytes, size - 1)
    Error(Nil) -> ""
  }
}
