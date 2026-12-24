//// The arguments of a call as one text: what the person sees, what is stored
//// and what the gateway says it will send are compared letter by letter. Pure.

import gleam/dict.{type Dict}
import gleam/dynamic/decode.{type Decoder}
import gleam/json.{type Json}
import gleam/list
import gleam/result
import gleam/string

/// The field of `_meta` that names the call to our hub. The server sees it too.
pub const call_key = "kumoren.dev/call"

/// The same JSON object with sorted keys, no spaces and no key twice.
pub fn normalize(text: String) -> Result(String, Nil) {
  parse(text) |> result.map(json.to_string)
}

pub fn parse(text: String) -> Result(Json, Nil) {
  json.parse(text, object()) |> result.replace_error(Nil)
}

/// The id of the call and its arguments in the `params` of `tools/call`.
pub fn read_params(params: String) -> Result(#(String, String), Nil) {
  let decoder = {
    use call_id <- decode.subfield(["_meta", call_key], decode.string)
    use arguments <- decode.field("arguments", object())
    decode.success(#(call_id, json.to_string(arguments)))
  }
  json.parse(params, decoder) |> result.replace_error(Nil)
}

fn object() -> Decoder(Json) {
  decode.map(decode.dict(decode.string, value()), sorted)
}

fn sorted(fields: Dict(String, Json)) -> Json {
  dict.to_list(fields)
  |> list.sort(fn(a, b) { string.compare(a.0, b.0) })
  |> json.object
}

fn value() -> Decoder(Json) {
  use <- decode.recursive
  decode.one_of(decode.map(decode.string, json.string), [
    decode.map(decode.int, json.int),
    decode.map(decode.float, json.float),
    decode.map(decode.bool, json.bool),
    decode.map(decode.list(value()), json.preprocessed_array),
    object(),
    decode.map(decode.optional(decode.string), json.nullable(_, json.string)),
  ])
}
