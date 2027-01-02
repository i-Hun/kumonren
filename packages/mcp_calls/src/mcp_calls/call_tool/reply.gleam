//// What a server answered to `tools/call`: only what the schema permits, unless
//// the operator lets the model see failure text. Pure.

import gleam/bit_array
import gleam/bool
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import mcp_calls/envelope
import mcp_calls/output_schema.{type Schema, type Value}
import mcp_calls/ports

/// What the gateway gave back.
pub type Reply {
  /// What the model may see of the answer.
  Answered(text: String)
  AnsweredWithDiagnostic(stored: String, display: String)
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
  ResourceText(String)
  /// An image or something else that is not text.
  Other
}

/// Bytes of the text of a failure that go to the model.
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

const failure_prefix = "the tool failed: "

/// The body is JSON, or a stream of events with the answer among them.
/// A program gets JSON that says whether the text is the answer. The error is
/// that of the whole body as JSON.
pub fn read(
  body: String,
  schema: Schema,
  reader: ports.Reader,
  show_error_text: Bool,
) -> Result(Reply, json.DecodeError) {
  envelope.read(body, decoder(schema, reader, show_error_text))
}

/// One of `result` and `error`. A notification has neither.
fn decoder(
  schema: Schema,
  reader: ports.Reader,
  show_error_text: Bool,
) -> Decoder(Reply) {
  decode.one_of(
    decode.at(["result"], result_decoder(schema, reader, show_error_text)),
    [
      decode.at(["error", "message"], decode.string)
      |> decode.map(fn(_) { Failed }),
    ],
  )
}

fn result_decoder(
  schema: Schema,
  reader: ports.Reader,
  show_error_text: Bool,
) -> Decoder(Reply) {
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
        Text(text) | ResourceText(text) -> text
        Other -> "[not a text, not shown]"
      }
    })
    |> string.join("\n")
  let ending = case failed {
    True -> ToolFailed
    False -> ToolDone
  }
  decode.success(case kind, failed, text {
    // How a no of the hub begins (`mcp_hub`). A server can say the same, so only
    // the record of the call tells whether it was sent.
    "complete", True, "kumonren refused: " <> code -> Refused(known(code))
    "complete", _, _ if reader == ports.ForProgram ->
      list.contains(parts, Other)
      |> for_program(schema, structured, ending, text, _)
      |> Answered
    "complete", True, _ if show_error_text ->
      case diagnostic_text(parts) {
        "" -> Answered(for_model(schema, structured, ending, text))
        diagnostic ->
          AnsweredWithDiagnostic(
            stored: for_model(schema, structured, ending, text),
            display: failure_prefix <> cut(diagnostic),
          )
      }
    "complete", _, _ -> Answered(for_model(schema, structured, ending, text))
    // The server wants something more from us before it does the work.
    _, _, _ -> Answered("the tool needs input that we cannot give")
  })
}

fn diagnostic_text(parts: List(Part)) -> String {
  list.filter_map(parts, fn(part) {
    case part {
      Text(text) if text != "" -> Ok(text)
      Text(_) | ResourceText(_) | Other -> Error(Nil)
    }
  })
  |> string.join("\n")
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
  ending: Ending,
  text: String,
  cannot_show: Bool,
) -> String {
  let field = fn(name, text) { [#(name, json.string(text))] }
  let is_empty = structured == None && text == ""
  let answer = case ending, is_empty {
    ToolFailed, _ -> Error(for_model(schema, structured, ending, text))
    ToolDone, True -> Ok(#("", output_schema.Complete))
    ToolDone, False ->
      shown(schema, structured, text) |> result.map_error(not_shown_to_string)
  }
  case answer {
    Error(problem) -> field("error", problem)
    Ok(#(text, extent)) if extent == output_schema.Partial || cannot_show -> [
      #("left_out", json.bool(True)),
      ..field("answer", text)
    ]
    Ok(#(text, _)) -> field("answer", text)
  }
  |> json.object
  |> json.to_string
}

/// Why a program does not get an answer.
type NotShown {
  /// Nothing in it is what the schema describes.
  NotAllowed
  TooLong(bytes: Int)
}

fn not_shown_to_string(problem: NotShown) -> String {
  case problem {
    NotAllowed -> done_text
    TooLong(bytes:) ->
      "done. The answer is not here: it has "
      <> int.to_string(bytes)
      <> " bytes, the limit is "
      <> int.to_string(whole_limit)
  }
}

/// The whole text and whether that is all of the answer.
fn shown(
  schema: Schema,
  structured: Option(Value),
  text: String,
) -> Result(#(String, output_schema.Extent), NotShown) {
  case output_schema.show(schema, structured:, text:) {
    output_schema.Hidden -> Error(NotAllowed)
    output_schema.Shown(text:, extent:) -> {
      let size = bit_array.byte_size(<<text:utf8>>)
      // A schema for texts shows nothing of an answer that is only structured.
      let extent = case text == "" && structured != None {
        True -> output_schema.Partial
        False -> extent
      }
      use <- bool.guard(size <= whole_limit, Ok(#(text, extent)))
      Error(TooLong(bytes: size))
    }
  }
}

fn for_model(
  schema: Schema,
  structured: Option(Value),
  ending: Ending,
  text: String,
) -> String {
  let #(silent, before, hidden, cut) = case ending {
    ToolFailed -> #(
      "the tool failed, without a text",
      failure_prefix,
      failed_text,
      cut,
    )
    ToolDone -> #("done, without a text", "", done_text, cut_answer)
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

/// A text, or a file that the server puts into its answer as text.
fn part_decoder() -> Decoder(Part) {
  use kind <- decode.field("type", decode.string)
  use text <- decode.optional_field("text", None, text_decoder())
  use embedded <- decode.then(decode.optionally_at(
    ["resource", "text"],
    None,
    text_decoder(),
  ))
  decode.success(case kind, text, embedded {
    "text", Some(text), _ -> Text(without_nul(text))
    "resource", _, Some(text) -> ResourceText(without_nul(text))
    _, _, _ -> Other
  })
}

fn text_decoder() -> Decoder(Option(String)) {
  decode.map(decode.string, Some)
}

/// PostgreSQL stores no zero character.
fn without_nul(text: String) -> String {
  string.replace(text, "\u{0000}", "")
}

/// An answer is kept for reading in parts, so more of it stays.
fn cut_answer(text: String) -> String {
  cut_to(text, whole_limit)
}

fn cut(text: String) -> String {
  cut_to(text, limit)
}

fn cut_to(text: String, limit: Int) -> String {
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
