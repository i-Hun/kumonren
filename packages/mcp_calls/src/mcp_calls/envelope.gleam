//// How an answer of a server comes: as JSON, or as a stream of events with the
//// answer among them. Pure.

import gleam/dynamic/decode.{type Decoder}
import gleam/json
import gleam/list
import gleam/result
import gleam/string

/// The first message that the decoder takes. The error is that of the whole body
/// as JSON.
pub fn read(body: String, decoder: Decoder(a)) -> Result(a, json.DecodeError) {
  case json.parse(body, decoder) {
    Ok(value) -> Ok(value)
    Error(error) ->
      string.replace(body, "\r\n", "\n")
      |> string.split("\n\n")
      |> list.find_map(fn(event) {
        string.split(event, "\n")
        |> list.filter_map(fn(line) {
          case line {
            "data:" <> data -> Ok(string.trim_start(data))
            _ -> Error(Nil)
          }
        })
        |> string.join("\n")
        |> json.parse(decoder)
      })
      |> result.replace_error(error)
  }
}
