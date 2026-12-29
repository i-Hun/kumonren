//// What of the answer to a keyed request may reach the sandbox: the fields that
//// the grant names, and nothing at all when they repeat the key.

import gleam/bit_array
import gleam/bool
import gleam/dict.{type Dict}
import gleam/dynamic/decode
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import gleam/uri

/// The most bytes of a filtered answer.
const limit = 8192

/// Shorter pieces of a key than this are not looked for.
const piece = 8

type Value {
  Object(Dict(String, Value))
  Array(List(Value))
  Scalar(Json)
}

/// `fields` are paths of object keys; an array on the way is passed through to
/// each of its items. `None` when the answer is not JSON, holds none of the
/// fields, is too long or repeats `key`.
pub fn filtered(
  body: BitArray,
  fields: List(List(String)),
  key: String,
) -> Option(String) {
  case json.parse_bits(body, value()) {
    Error(_) -> None
    Ok(found) ->
      case only(found, fields) {
        None -> None
        Some(kept) -> {
          let text = kept |> encode |> json.to_string
          case
            bit_array.byte_size(<<text:utf8>>) > limit || repeats(text, key)
          {
            True -> None
            False -> Some(text)
          }
        }
      }
  }
}

fn value() -> decode.Decoder(Value) {
  use <- decode.recursive
  let text = decode.map(decode.string, fn(one) { Scalar(json.string(one)) })
  decode.one_of(text, [
    decode.map(decode.bool, fn(one) { Scalar(json.bool(one)) }),
    decode.map(decode.int, fn(one) { Scalar(json.int(one)) }),
    decode.map(decode.float, fn(one) { Scalar(json.float(one)) }),
    decode.map(decode.list(value()), Array),
    decode.map(decode.dict(decode.string, value()), Object),
    decode.success(Scalar(json.null())),
  ])
}

fn only(from: Value, fields: List(List(String))) -> Option(Value) {
  use <- bool.guard(list.contains(fields, []), Some(from))
  case from {
    Scalar(_) -> None
    Array(items) ->
      Some(
        Array(
          list.filter_map(items, fn(item) {
            option.to_result(only(item, fields), Nil)
          }),
        ),
      )
    Object(entries) -> {
      let kept =
        dict.to_list(entries)
        |> list.filter_map(fn(entry) {
          let below =
            list.filter_map(fields, fn(path) {
              case path {
                [first, ..rest] if first == entry.0 -> Ok(rest)
                _ -> Error(Nil)
              }
            })
          case below {
            [] -> Error(Nil)
            _ ->
              case only(entry.1, below) {
                Some(kept) -> Ok(#(entry.0, kept))
                None -> Error(Nil)
              }
          }
        })
      case kept {
        [] -> None
        _ -> Some(Object(dict.from_list(kept)))
      }
    }
  }
}

fn encode(value: Value) -> Json {
  case value {
    Scalar(one) -> one
    Array(items) -> json.array(items, encode)
    Object(entries) ->
      dict.to_list(entries)
      |> list.map(fn(entry) { #(entry.0, encode(entry.1)) })
      |> json.object
  }
}

/// Whether any piece of the key, plain or in a common encoding, is in the text.
fn repeats(text: String, key: String) -> Bool {
  let text = string.lowercase(text)
  [
    key,
    bit_array.base64_encode(<<key:utf8>>, False),
    bit_array.base64_url_encode(<<key:utf8>>, False),
    bit_array.base16_encode(<<key:utf8>>),
    uri.percent_encode(key),
  ]
  |> list.any(fn(form) { holds(text, string.lowercase(form)) })
}

fn holds(text: String, form: String) -> Bool {
  case string.length(form) <= piece {
    True -> string.contains(text, form)
    False ->
      string.contains(text, string.slice(form, 0, piece))
      || holds(text, string.drop_start(form, 1))
  }
}
