//// Answers of Airflow as an agent reads them: the fields that say something about
//// the work, and the end of a log. Pure.

import gleam/bit_array
import gleam/bool
import gleam/dict
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string

pub type Shape {
  /// A list under this name, with these fields of each entry.
  Rows(name: String, fields: List(String))
  /// These fields of one object.
  Fields(List(String))
  Log
}

/// Bytes of a log. Its end says why a task failed, and the hub shows a model only
/// the first 20000 of an answer.
const log_limit = 19_000

/// Airflow leaves out some fields in some versions. An answer of another shape
/// goes on as it is.
pub fn read(shape: Shape, text: String) -> String {
  case shape {
    Rows(name:, fields:) -> parsed(text, rows(name, fields))
    Fields(fields) -> parsed(text, entry(fields))
    Log -> log(text)
  }
}

fn parsed(text: String, decoder: Decoder(Json)) -> String {
  json.parse(text, decoder) |> result.map(json.to_string) |> result.unwrap(text)
}

fn rows(name: String, fields: List(String)) -> Decoder(Json) {
  use entries <- decode.field(name, decode.list(entry(fields)))
  use total <- decode.optional_field(
    "total_entries",
    None,
    decode.optional(decode.int),
  )
  let total = case total {
    None -> []
    Some(total) -> [#("total", json.int(total))]
  }
  decode.success(
    json.object([#(name, json.preprocessed_array(entries)), ..total]),
  )
}

fn entry(fields: List(String)) -> Decoder(Json) {
  use found <- decode.map(decode.dict(decode.string, decode.optional(any())))
  list.filter_map(fields, fn(name) {
    case dict.get(found, name) {
      Ok(Some(value)) -> Ok(#(name, value))
      Ok(None) | Error(Nil) -> Error(Nil)
    }
  })
  |> json.object
}

/// Any JSON as it is.
pub fn any() -> Decoder(Json) {
  use <- decode.recursive
  decode.one_of(decode.map(decode.string, json.string), [
    decode.map(decode.int, json.int),
    decode.map(decode.float, json.float),
    decode.map(decode.bool, json.bool),
    decode.map(decode.list(any()), json.preprocessed_array),
    decode.map(decode.dict(decode.string, any()), fn(fields) {
      json.object(dict.to_list(fields))
    }),
    decode.map(decode.optional(decode.string), json.nullable(_, json.string)),
  ])
}

/// Airflow 2 gives text. Airflow 3 gives a list of lines, or of objects with the
/// text in `event` and an exception beside it.
fn log(text: String) -> String {
  let line = {
    use event <- decode.field("event", decode.string)
    use time <- decode.optional_field("timestamp", "", decode.string)
    use errors <- decode.optional_field(
      "error_detail",
      [],
      decode.one_of(decode.list(exception()), [decode.success([])]),
    )
    [string.trim(time <> " " <> event), ..errors]
    |> string.join("\n")
    |> decode.success
  }
  let lines = decode.list(decode.one_of(line, [decode.string]))
  json.parse(text, decode.at(["content"], lines))
  |> result.map(string.join(_, "\n"))
  |> result.unwrap(text)
  |> ending
}

fn ending(text: String) -> String {
  let bytes = <<text:utf8>>
  let size = bit_array.byte_size(bytes)
  use <- bool.guard(size <= log_limit, text)
  let from = fn(start) {
    bit_array.slice(bytes, start, size - start)
    |> result.try(bit_array.to_string)
  }
  // A letter has up to four bytes, and the cut may be inside of one.
  let start = size - log_limit
  let end =
    list.find_map([start, start + 1, start + 2, start + 3], from)
    |> result.unwrap("")
  "[the beginning is left out]\n" <> end
}

fn exception() -> Decoder(String) {
  let frame = {
    use file <- decode.field("filename", decode.string)
    use line <- decode.field("lineno", decode.int)
    use name <- decode.field("name", decode.string)
    let place = file <> ", line " <> int.to_string(line)
    decode.success("  " <> place <> ", in " <> name)
  }
  use kind <- decode.field("exc_type", decode.string)
  use value <- decode.field("exc_value", decode.string)
  use frames <- decode.optional_field("frames", [], decode.list(frame))
  list.append(frames, [kind <> ": " <> value])
  |> string.join("\n")
  |> decode.success
}
