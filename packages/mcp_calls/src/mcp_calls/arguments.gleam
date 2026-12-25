//// The arguments of a call as one text: what the person sees, what is stored
//// and what the gateway says it will send are compared letter by letter. Pure.

import gleam/dict.{type Dict}
import gleam/dynamic/decode.{type Decoder}
import gleam/float
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

/// The field of `_meta` that names the call to our hub. The server sees it too.
pub const call_key = "kumonren.dev/call"

/// The arguments have sorted keys, no spaces and no key twice.
pub fn read_call(text: String) -> Result(#(String, String), json.DecodeError) {
  let decoder = {
    use tool <- decode.field("tool", decode.string)
    use arguments <- decode.field("arguments", object(json.string))
    decode.success(#(tool, json.to_string(arguments)))
  }
  json.parse(text, decoder)
}

/// The same arguments with something else in place of each text.
pub fn map_texts(
  text: String,
  with: fn(String) -> Json,
) -> Result(String, json.DecodeError) {
  json.parse(text, object(with))
  // A number that came in has to be exact too.
  |> result.try(fn(arguments) { parse(json.to_string(arguments)) })
  |> result.map(json.to_string)
}

/// An object with sorted keys. It refuses a number that the gateway would
/// change.
pub fn parse(text: String) -> Result(Json, json.DecodeError) {
  json.parse(text, object(json.string))
}

/// The gateway reads and writes numbers again. It takes the digits as one whole
/// number and multiplies it by a power of ten. Up to these limits both steps are
/// exact. Beyond them the person would see another number than the server gets.
const largest_digits = 9_007_199_254_740_992

const largest_power = 22

fn exact(
  value: number,
  write: fn(number) -> Json,
  check: fn(number) -> Bool,
) -> Decoder(Json) {
  case check(value) {
    True -> decode.success(write(value))
    False ->
      decode.failure(write(value), "a number that the gateway does not change")
  }
}

/// Whole numbers stay as they are up to 64 bits.
fn is_exact_int(value: Int) -> Bool {
  value >= -9_223_372_036_854_775_808 && value <= 9_223_372_036_854_775_807
}

fn is_exact_float(value: Float) -> Bool {
  let text = float.to_string(value)
  let #(mantissa, exponent) =
    string.split_once(text, "e") |> result.unwrap(#(text, "0"))
  let #(whole, decimals) =
    string.split_once(mantissa, ".") |> result.unwrap(#(mantissa, ""))
  case int.parse(whole <> decimals), int.parse(exponent) {
    Ok(digits), Ok(exponent) ->
      int.absolute_value(digits) <= largest_digits
      && int.absolute_value(exponent - string.length(decimals)) <= largest_power
    _, _ -> False
  }
}

/// The id of the call and its arguments in the `params` of `tools/call`.
pub fn read_params(
  params: String,
) -> Result(#(String, String), json.DecodeError) {
  let decoder = {
    use call_id <- decode.subfield(["_meta", call_key], decode.string)
    use arguments <- decode.field("arguments", object(json.string))
    decode.success(#(call_id, json.to_string(arguments)))
  }
  json.parse(params, decoder)
}

fn object(write: fn(String) -> Json) -> Decoder(Json) {
  decode.map(decode.dict(decode.string, value(write)), sorted)
}

fn sorted(fields: Dict(String, Json)) -> Json {
  dict.to_list(fields)
  |> list.sort(fn(a, b) { string.compare(a.0, b.0) })
  |> json.object
}

/// Whether an address stands in the arguments beside `opened`, the one that the
/// call opens. A link without a host leads somewhere only from an opened page. The
/// place inside of a page can hold both.
pub fn bring_address(arguments: String, opened: Option(String)) -> Bool {
  json.parse(arguments, texts())
  |> result.unwrap([])
  |> list.any(fn(text) {
    let visible = visible(text)
    let written = case Some(text) == opened, string.split_once(visible, "#") {
      True, Ok(#(_, place)) -> place
      True, Error(Nil) -> ""
      False, _ -> visible
    }
    string.contains(written, "://")
    || { opened != None && string.contains(written, "](") }
  })
}

/// Only what can be a mark of an address. Whoever repeats a text may lose what
/// stands between two marks: a backslash, a space, a character that nobody sees.
fn visible(text: String) -> String {
  string.to_utf_codepoints(text)
  |> list.filter(fn(codepoint) {
    let number = string.utf_codepoint_to_int(codepoint)
    number > 32 && number < 127 && number != 92
  })
  |> string.from_utf_codepoints
}

/// All texts in a value, and the names of its fields.
fn texts() -> Decoder(List(String)) {
  use <- decode.recursive
  decode.one_of(decode.map(decode.string, list.wrap), [
    decode.map(decode.list(texts()), list.flatten),
    decode.dict(decode.string, texts())
      |> decode.map(fn(fields) {
        list.append(dict.keys(fields), list.flatten(dict.values(fields)))
      }),
    decode.success([]),
  ])
}

/// `write` gives the JSON of a text.
fn value(write: fn(String) -> Json) -> Decoder(Json) {
  use <- decode.recursive
  decode.one_of(decode.map(decode.string, write), [
    decode.then(decode.int, exact(_, json.int, is_exact_int)),
    decode.then(decode.float, exact(_, json.float, is_exact_float)),
    decode.map(decode.bool, json.bool),
    decode.map(decode.list(value(write)), json.preprocessed_array),
    object(write),
    decode.map(decode.optional(decode.string), json.nullable(_, json.string)),
  ])
}
