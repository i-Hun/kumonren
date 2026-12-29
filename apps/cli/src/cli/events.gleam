//// The events of a turn, cut out of the stream of server-sent events. Pure.

import gleam/bit_array
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

pub type Event {
  Event(
    sequence: Int,
    kind: String,
    /// The model request that wrote a part of the reply.
    request: Option(String),
    text: Option(String),
    /// The event as the API wrote it.
    data: String,
  )
}

/// The whole events in these bytes, and the bytes of the one that is not
/// complete yet.
pub fn split(bytes: BitArray) -> #(List(Event), BitArray) {
  split_from(bytes, [])
}

fn split_from(bytes: BitArray, found: List(Event)) -> #(List(Event), BitArray) {
  case end_of_frame(bytes, 0) {
    None -> #(list.reverse(found), bytes)
    Some(length) -> {
      let size = bit_array.byte_size(bytes) - length - 2
      let frame = bit_array.slice(bytes, 0, length)
      let rest = bit_array.slice(bytes, length + 2, size) |> result.unwrap(<<>>)
      let read =
        frame
        |> result.try(bit_array.to_string)
        |> option.from_result
        |> option.then(event)
      case read {
        Some(event) -> split_from(rest, [event, ..found])
        None -> split_from(rest, found)
      }
    }
  }
}

fn end_of_frame(bytes: BitArray, length: Int) -> Option(Int) {
  case bytes {
    <<"\n\n":utf8, _:bits>> -> Some(length)
    <<_, rest:bits>> -> end_of_frame(rest, length + 1)
    _ -> None
  }
}

fn event(frame: String) -> Option(Event) {
  let data =
    string.split(frame, "\n")
    |> list.filter_map(fn(line) {
      case line {
        "data: " <> data -> Ok(data)
        "data:" <> data -> Ok(data)
        _ -> Error(Nil)
      }
    })
    |> string.join("\n")
  let decoder = {
    use sequence <- decode.field("sequence", decode.int)
    use kind <- decode.field("kind", decode.string)
    use request <- decode.optional_field(
      "facts",
      None,
      decode.optionally_at(
        ["request_id"],
        None,
        decode.map(decode.string, Some),
      ),
    )
    use text <- decode.optional_field(
      "text",
      None,
      decode.optional(decode.string),
    )
    decode.success(Event(sequence:, kind:, request:, text:, data:))
  }
  json.parse(data, decoder) |> option.from_result
}

/// The turn of an event, as the API wrote it.
pub fn turn_id(data: String) -> Option(String) {
  json.parse(data, decode.at(["turn_id"], decode.string))
  |> option.from_result
}
