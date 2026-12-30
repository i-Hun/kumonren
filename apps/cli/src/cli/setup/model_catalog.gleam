//// The model names published by an OpenAI-compatible gateway.

import cli/config
import cli/setup/world.{type Unlisted, Unlisted}
import ffi
import gleam/bit_array
import gleam/dynamic/decode
import gleam/json
import gleam/result

pub fn discover(
  trust: ffi.Authorities,
  url: String,
  headers: List(#(String, String)),
) -> Result(List(String), Unlisted) {
  case
    ffi.http_trusting(
      trust,
      ffi.HttpGet,
      config.without_slash(url) <> "/models",
      headers,
      5000,
    )
  {
    Ok(#(200, _, bytes)) -> {
      let ids = decode.list(decode.at(["id"], decode.string))
      use body <- result.try(
        bit_array.to_string(bytes) |> result.replace_error(Unlisted),
      )
      json.parse(body, decode.at(["data"], ids))
      |> result.replace_error(Unlisted)
    }
    _ -> Error(Unlisted)
  }
}
