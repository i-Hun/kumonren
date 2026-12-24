//// What a server answered to `tools/call`, as text for the model: only what the
//// schema of the result allows, also when the tool failed. Pure.

import gleam/bit_array
import gleam/bool
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import mcp_calls/output_schema.{type Schema, type Value}

/// What the gateway gave back.
pub type Reply {
  /// What the model may see of the answer.
  Answered(text: String)
  /// The hub told the gateway not to send the call.
  Refused(code: String)
  /// The gateway says the same when the server refused the message and when
  /// nobody knows what the server did. Its message may quote the server.
  Failed
}

/// What the server says of the work of its tool.
type Ending {
  ToolDone
  ToolFailed
}

type Part {
  Text(String)
  /// An image or something else that is not text.
  Other
}

/// Bytes that go to the model.
const limit = 20_000

const code_limit = 40

const left_out_text = "[the answer had more, which you may not see]"

const done_text =
  "done. The answer is not shown: it is not what the tool is allowed to show"

const failed_text =
  "the tool failed. Its message is not shown: it is not what the tool is allowed to show"

/// The body is no answer, and as a stream it has none. The error is that of the
/// whole body as JSON.
pub type NoAnswer {
  NoAnswer(error: json.DecodeError)
}

/// The body is JSON, or a stream of events with the answer among them.
pub fn read(body: String, schema: Schema) -> Result(Reply, NoAnswer) {
  case json.parse(body, decoder(schema)) {
    Ok(reply) -> Ok(reply)
    Error(error) ->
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
        |> json.parse(decoder(schema))
      })
      |> result.replace_error(NoAnswer(error))
  }
}

/// One of `result` and `error`. A notification has neither.
fn decoder(schema: Schema) -> Decoder(Reply) {
  decode.one_of(decode.at(["result"], result_decoder(schema)), [
    decode.at(["error", "message"], decode.string)
    |> decode.map(fn(_) { Failed }),
  ])
}

fn result_decoder(schema: Schema) -> Decoder(Reply) {
  use parts <- decode.optional_field("content", [], decode.list(part_decoder()))
  use structured <- decode.optional_field(
    "structuredContent",
    None,
    decode.optional(output_schema.value()),
  )
  use failed <- decode.optional_field("isError", False, decode.bool)
  use kind <- decode.optional_field("resultType", "complete", decode.string)
  let text =
    list.map(parts, fn(part) {
      case part {
        Text(text) -> text
        Other -> "[not a text, not shown]"
      }
    })
    |> string.join("\n")
    // PostgreSQL stores no zero character.
    |> string.replace("\u{0000}", "")
  decode.success(case kind, failed, text {
    // How a no of the hub begins (`mcp_hub`). A server can say the same, so only
    // the record of the call tells whether it was sent.
    "complete", True, "kumoren refused: " <> code -> Refused(known(code))
    "complete", True, _ ->
      Answered(answer(schema, structured, ToolFailed, text))
    "complete", False, _ -> Answered(answer(schema, structured, ToolDone, text))
    // The server wants something more from us before it does the work.
    _, _, _ -> Answered("the tool needs input that we cannot give")
  })
}

/// A code of the hub is one word. A server that pretends may write anything.
fn known(code: String) -> String {
  let letters = string.to_graphemes("abcdefghijklmnopqrstuvwxyz_")
  let characters = string.to_graphemes(string.slice(code, 0, code_limit + 1))
  let short = list.length(characters) <= code_limit
  case short && list.all(characters, list.contains(letters, _)) {
    True -> code
    False -> "unknown"
  }
}

fn answer(
  schema: Schema,
  structured: Option(Value),
  ending: Ending,
  text: String,
) -> String {
  let #(silent, before, hidden) = case ending {
    ToolFailed -> #(
      "the tool failed, without a text",
      "the tool failed: ",
      failed_text,
    )
    ToolDone -> #("done, without a text", "", done_text)
  }
  use <- bool.guard(structured == None && text == "", silent)
  case output_schema.show(schema, structured:, text:) {
    output_schema.Hidden -> hidden
    output_schema.Shown(text: "", ..) -> silent
    output_schema.Shown(text:, extent: output_schema.Complete) ->
      before <> cut(text)
    output_schema.Shown(text:, extent: output_schema.Partial) ->
      before <> cut(text) <> "\n" <> left_out_text
  }
}

fn part_decoder() -> Decoder(Part) {
  use kind <- decode.field("type", decode.string)
  use text <- decode.optional_field("text", None, text_decoder())
  decode.success(case kind, text {
    "text", Some(text) -> Text(text)
    _, _ -> Other
  })
}

fn text_decoder() -> Decoder(Option(String)) {
  decode.map(decode.string, Some)
}

fn cut(text: String) -> String {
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
