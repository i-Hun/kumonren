//// The arguments of a call as a person reads them: a field on each line, a long
//// text as it is written. Nothing is left out, and different arguments never look
//// the same. Pure.

import gleam/dict
import gleam/dynamic/decode.{type Decoder}
import gleam/float
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

type Shape {
  Text(String)
  /// A number, a truth value or null, as JSON writes it.
  Word(String)
  Items(List(Shape))
  Fields(List(#(String, Shape)))
}

/// `arguments` is a JSON object. Another text comes back as its only line.
pub fn lines(arguments: String) -> List(String) {
  json.parse(arguments, shape())
  |> result.map(block)
  |> result.unwrap([arguments])
}

fn shape() -> Decoder(Shape) {
  use <- decode.recursive
  decode.one_of(decode.map(decode.string, Text), [
    decode.map(decode.int, fn(number) { Word(int.to_string(number)) }),
    decode.map(decode.float, fn(number) { Word(float.to_string(number)) }),
    decode.map(decode.bool, fn(truth) { Word(json.to_string(json.bool(truth))) }),
    decode.map(decode.list(shape()), Items),
    decode.map(decode.dict(decode.string, shape()), fn(fields) {
      dict.to_list(fields)
      |> list.sort(fn(a, b) { string.compare(a.0, b.0) })
      |> Fields
    }),
    decode.map(decode.optional(decode.string), fn(_) { Word("null") }),
  ])
}

fn block(shape: Shape) -> List(String) {
  use <- option.lazy_unwrap(on_one_line(shape) |> option.map(list.wrap))
  case shape {
    Items(items) -> list.flat_map(items, item)
    Fields(fields) -> list.flat_map(fields, field)
    Text(text) | Word(text) ->
      string.split(text, "\n") |> list.map(fn(line) { "| " <> line })
  }
}

fn on_one_line(shape: Shape) -> Option(String) {
  case shape {
    Text(text) ->
      case is_long(text), is_plain(text) {
        True, _ -> None
        _, True -> Some(text)
        _, False -> Some(quoted(text))
      }
    Word(text) -> Some(text)
    Items([]) -> Some("[]")
    Fields([]) -> Some("{}")
    Items(_) | Fields(_) -> None
  }
}

fn field(field: #(String, Shape)) -> List(String) {
  let name = case is_name(field.0) {
    True -> field.0
    False -> quoted(field.0)
  }
  case on_one_line(field.1) {
    Some(line) -> [name <> ": " <> line]
    None -> [name <> ":", ..list.map(block(field.1), fn(line) { "  " <> line })]
  }
}

fn item(item: Shape) -> List(String) {
  let lines = case item {
    Text(text) ->
      case is_long(text) || !is_like_more(text) {
        True -> block(item)
        False -> [quoted(text)]
      }
    Word(_) | Items(_) | Fields(_) -> block(item)
  }
  list.index_map(lines, fn(line, index) {
    case index {
      0 -> "- " <> line
      _ -> "  " <> line
    }
  })
}

/// In a list this text would look like a field, or like a list of its own.
fn is_like_more(text: String) -> Bool {
  string.contains(text, ":") || string.starts_with(text, "-")
}

/// It has several lines, and all that is in it can be seen.
fn is_long(text: String) -> Bool {
  string.contains(text, "\n") && !has_controls(text)
}

/// Without quotes it cannot be taken for something else than a text.
fn is_plain(text: String) -> Bool {
  text != ""
  && string.trim(text) == text
  && !string.contains(text, "\t")
  && !has_controls(text)
  && json.parse(text, decode.dynamic) |> result.is_error
}

/// JSON writes such a character as a code that can be seen.
fn has_controls(text: String) -> Bool {
  string.to_utf_codepoints(text)
  |> list.map(string.utf_codepoint_to_int)
  |> list.any(fn(code) { code < 32 && code != 9 && code != 10 })
}

const name_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-."

fn is_name(text: String) -> Bool {
  text != ""
  && string.to_graphemes(text) |> list.all(string.contains(name_characters, _))
}

fn quoted(text: String) -> String {
  json.string(text) |> json.to_string
}
