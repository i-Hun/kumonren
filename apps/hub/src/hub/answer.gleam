//// The answer of an engine. The engine is not trusted, so the hub stores its
//// own encoding of what it parsed and takes the citations from that text,
//// never from a list beside it.

import gleam/dict.{type Dict}
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/result
import gleam/string
import mcp_hub

/// Why the text of an engine is no answer.
pub type AnswerError {
  NotDecoded(json.DecodeError)
  NoText
  /// Something is beside `text`, or `text` is there twice.
  NotOneField
  BlankText
}

/// The text of an answer `{"text": "…"}`. Anything beside that one field
/// refuses it.
pub fn personal(answer: String) -> Result(String, AnswerError) {
  single_string(answer, "text")
}

/// One non-blank string, with neither duplicate keys nor extra arguments.
pub fn single_string(
  answer: String,
  field: String,
) -> Result(String, AnswerError) {
  let fields = decode.dict(decode.string, decode.string)
  use values <- result.try(
    json.parse(answer, fields) |> result.map_error(NotDecoded),
  )
  use text <- result.try(
    dict.get(values, field) |> result.replace_error(NoText),
  )
  // JSON decoding merges duplicate keys. A single string pair has exactly
  // four unescaped quotes, even when the text itself contains JSON.
  let parts =
    answer
    |> string.replace("\\\\", "")
    |> string.replace("\\\"", "")
    |> string.split("\"")
  case parts, string.trim(text) {
    [_, _, _, _, _], "" -> Error(BlankText)
    [_, _, _, _, _], _ -> Ok(text)
    _, _ -> Error(NotOneField)
  }
}

/// The same answer written again. A reader of JSON may take another of two
/// equal keys than the hub, so only one of them may be left. `null` is refused.
pub fn normalize(answer: String) -> Result(String, AnswerError) {
  json.parse(from: answer, using: tree_decoder())
  |> result.map_error(NotDecoded)
  |> result.map(json.to_string)
}

/// Takes any JSON and writes the keys of objects sorted. `null` is refused.
pub fn tree_decoder() -> decode.Decoder(json.Json) {
  use <- decode.recursive
  decode.one_of(decode.string |> decode.map(json.string), [
    decode.int |> decode.map(json.int),
    decode.float |> decode.map(json.float),
    decode.bool |> decode.map(json.bool),
    decode.list(tree_decoder()) |> decode.map(json.preprocessed_array),
    decode.dict(decode.string, tree_decoder()) |> decode.map(object),
  ])
}

pub fn fields_decoder() -> decode.Decoder(Dict(String, json.Json)) {
  decode.dict(decode.string, tree_decoder())
}

/// Sorted keys: a repeated `finish` must give the same text.
pub fn object(fields: Dict(String, json.Json)) -> json.Json {
  fields
  |> dict.to_list
  |> list.sort(fn(a, b) { string.compare(a.0, b.0) })
  |> json.object
}

/// An answer is a JSON object with `deltas`, and every delta names at least one
/// citation. Two equal reports have no delta and no citation.
pub fn citations(
  answer: String,
) -> Result(List(mcp_hub.Citation), AnswerError) {
  json.parse(
    from: answer,
    using: decode.at(["deltas"], decode.list(delta_decoder())),
  )
  |> result.map_error(NotDecoded)
  |> result.map(list.flatten)
}

/// The citations of one delta. A delta without any is refused.
pub fn delta_decoder() -> decode.Decoder(List(mcp_hub.Citation)) {
  use citations <- decode.field("citations", decode.list(citation_decoder()))
  case citations {
    [] -> decode.failure(citations, "a citation")
    _ -> decode.success(citations)
  }
}

fn citation_decoder() -> decode.Decoder(mcp_hub.Citation) {
  use document <- decode.field("report", decode.string)
  use pointer <- decode.field("pointer", decode.string)
  use value <- decode.field("value", decode.int)
  decode.success(mcp_hub.citation(document, pointer, value))
}
