//// The body of a keyed request: base64 on the way from the launcher, JSON at
//// the endpoint.

import gleam/bit_array
import gleam/dict
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result

pub type BadBody {
  BadBody
}

/// Reads the body from the fields of a launcher callback.
pub fn of(
  fields: dict.Dict(String, String),
) -> Result(Option(String), BadBody) {
  case dict.size(fields), dict.get(fields, "body") {
    8, Error(Nil) -> Ok(None)
    9, Ok(body) ->
      bit_array.base64_decode(body)
      |> result.try(bit_array.to_string)
      |> result.map(Some)
      |> result.replace_error(BadBody)
    _, _ -> Error(BadBody)
  }
}

/// Only a write may have a body, and it must be JSON.
pub fn sound(method: String, body: Option(String)) -> Bool {
  case body {
    None -> True
    Some(text) ->
      list.contains(["POST", "PUT", "PATCH"], method)
      && result.is_ok(json.parse(text, decode.dynamic))
  }
}
