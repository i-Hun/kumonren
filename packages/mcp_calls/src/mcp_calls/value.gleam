//// One small value of an answer: what a plan takes from it or expects in it.
//// Pure.

import gleam/bool
import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/result
import gleam/string

pub type Value {
  Text(String)
  Whole(Int)
  Truth(Bool)
}

pub fn decoder() -> Decoder(Value) {
  decode.one_of(decode.map(decode.string, Text), [
    decode.map(decode.int, Whole),
    decode.map(decode.bool, Truth),
  ])
}

pub fn to_json(value: Value) -> Json {
  case value {
    Text(text) -> json.string(text)
    Whole(number) -> json.int(number)
    Truth(truth) -> json.bool(truth)
  }
}

/// As it stands inside of a longer text.
pub fn to_text(value: Value) -> String {
  case value {
    Text(text) -> text
    Whole(number) -> int.to_string(number)
    Truth(True) -> "true"
    Truth(False) -> "false"
  }
}

/// A JSON pointer (RFC 6901): empty for all of the answer.
pub fn is_place(place: String) -> Bool {
  { place == "" || string.starts_with(place, "/") }
  && string.length(place) <= 200
  && one_line(place)
}

/// A person sees where it ends.
pub fn one_line(text: String) -> Bool {
  !list.any(["\n", "\r", "\t"], string.contains(text, _))
}

/// Why there is no value at a place.
pub type NoValue {
  NothingThere
  /// An object, a list, a fraction or null.
  NotSimple
}

/// The value at a place in the answer of a tool. The answer is a text, and any
/// place but the empty one is inside of the JSON in it.
pub fn at(answer: String, place: String) -> Result(Value, NoValue) {
  let parsed =
    json.parse(answer, decode.dynamic)
    |> result.replace_error(NothingThere)
    |> result.try(walk(_, steps(place)))
    |> result.try(fn(found) {
      decode.run(found, decoder()) |> result.replace_error(NotSimple)
    })
  use <- bool.guard(result.is_error(parsed) && place == "", Ok(Text(answer)))
  parsed
}

fn steps(place: String) -> List(String) {
  string.split(place, "/")
  |> list.drop(1)
  |> list.map(fn(step) {
    string.replace(step, "~1", "/") |> string.replace("~0", "~")
  })
}

fn walk(data: Dynamic, steps: List(String)) -> Result(Dynamic, NoValue) {
  case steps {
    [] -> Ok(data)
    [step, ..rest] -> {
      let field = decode.run(data, decode.at([step], decode.dynamic))
      let item = {
        use index <- result.try(int.parse(step))
        use items <- result.try(
          decode.run(data, decode.list(decode.dynamic))
          |> result.replace_error(Nil),
        )
        use <- bool.guard(index < 0, Error(Nil))
        list.drop(items, index) |> list.first
      }
      field
      |> result.replace_error(Nil)
      |> result.or(item)
      |> result.replace_error(NothingThere)
      |> result.try(walk(_, rest))
    }
  }
}
