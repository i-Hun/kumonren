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

pub type Reply {
  /// What the model may see of the answer.
  Answered(text: String)
  /// The hub told the gateway not to send the call.
  Refused(code: String)
  /// The gateway says the same when the server refused the message and when
  /// nobody knows what the server did. Its message may quote the server.
  Failed
}

type Part {
  Text(String)
  /// An image or something else that is not text.
  Other
}

/// Bytes that go to the model.
const limit = 20_000

/// Bytes that go to a file, where a program reads them. A cut file is worth
/// nothing to it, so a longer answer is an error.
const whole_limit = 262_144

const code_limit = 40

const left_out_text = "[the answer had more, which you may not see]"

const done_text =
  "done. The answer is not shown: it is not what the tool is allowed to show"

const failed_text =
  "the tool failed. Its message is not shown: it is not what the tool is allowed to show"

/// The body is JSON, or a stream of events with the answer among them. `whole`
/// is for a program: JSON that says whether the text is the answer.
pub fn read(body: String, schema: Schema, whole: Bool) -> Result(Reply, Nil) {
  case json.parse(body, decoder(schema, whole)) {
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
        |> json.parse(decoder(schema, whole))
      })
      |> result.replace_error(Nil)
  }
}

/// One of `result` and `error`. A notification has neither.
fn decoder(schema: Schema, whole: Bool) -> Decoder(Reply) {
  decode.one_of(decode.at(["result"], result_decoder(schema, whole)), [
    decode.at(["error", "message"], decode.string)
    |> decode.map(fn(_) { Failed }),
  ])
}

fn result_decoder(schema: Schema, whole: Bool) -> Decoder(Reply) {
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
    "complete", True, "kumonren refused: " <> code -> Refused(known(code))
    "complete", _, _ if whole ->
      list.contains(parts, Other)
      |> for_program(schema, structured, failed, text, _)
      |> Answered
    "complete", _, _ -> Answered(for_model(schema, structured, failed, text))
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

/// `{"answer": ...}`, with `"left_out": true` when there was more, or
/// `{"error": ...}`. `cannot_show` says that a part of it is not a text.
fn for_program(
  schema: Schema,
  structured: Option(Value),
  failed: Bool,
  text: String,
  cannot_show: Bool,
) -> String {
  let field = fn(name, text) { [#(name, json.string(text))] }
  let is_empty = structured == None && text == ""
  let answer = case failed, is_empty {
    True, _ -> Error(for_model(schema, structured, failed, text))
    False, True -> Ok(#("", False))
    False, False -> shown(schema, structured, text)
  }
  case answer {
    Error(problem) -> field("error", problem)
    Ok(#(text, left_out)) if left_out || cannot_show -> [
      #("left_out", json.bool(True)),
      ..field("answer", text)
    ]
    Ok(#(text, _)) -> field("answer", text)
  }
  |> json.object
  |> json.to_string
}

/// The whole text and whether there was more, or why there is none.
fn shown(
  schema: Schema,
  structured: Option(Value),
  text: String,
) -> Result(#(String, Bool), String) {
  case output_schema.show(schema, structured:, text:) {
    output_schema.Hidden -> Error(done_text)
    output_schema.Shown(text:, left_out:) -> {
      let size = bit_array.byte_size(<<text:utf8>>)
      // A schema for texts shows nothing of an answer that is only structured.
      let left_out = left_out || { text == "" && structured != None }
      use <- bool.guard(size <= whole_limit, Ok(#(text, left_out)))
      Error(
        "done. The answer is not here: it has "
        <> int.to_string(size)
        <> " bytes, the limit is "
        <> int.to_string(whole_limit),
      )
    }
  }
}

fn for_model(
  schema: Schema,
  structured: Option(Value),
  failed: Bool,
  text: String,
) -> String {
  let #(silent, before, hidden) = case failed {
    True -> #(
      "the tool failed, without a text",
      "the tool failed: ",
      failed_text,
    )
    False -> #("done, without a text", "", done_text)
  }
  use <- bool.guard(structured == None && text == "", silent)
  case output_schema.show(schema, structured:, text:) {
    output_schema.Hidden -> hidden
    output_schema.Shown(text: "", ..) -> silent
    output_schema.Shown(text:, left_out: False) -> before <> cut(text)
    output_schema.Shown(text:, left_out: True) ->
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
