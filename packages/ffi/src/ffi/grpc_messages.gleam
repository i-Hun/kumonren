//// What `grpcbox` sends to the process of a call, as typed values.

import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode
import gleam/erlang/atom
import gleam/int
import gleam/result
import gleam/uri

pub type Event {
  Data(BitArray)
  Ended(status: Int, message: String)
  Lost
  Other
}

/// `{data, Id, Bytes}`, `{trailers, Id, {Status, Message, Metadata}}`,
/// `{eos, Id}` and `{'DOWN', ...}`, see `grpcbox_client_stream`.
pub fn event(message: Dynamic) -> Event {
  let decoder = {
    use tag <- decode.field(0, atom.decoder())
    case atom.to_string(tag) {
      "data" -> decode.at([2], decode.bit_array) |> decode.map(Data)
      "trailers" -> {
        use status <- decode.subfield([2, 0], decode.string)
        use message <- decode.subfield(
          [2, 1],
          decode.one_of(decode.string, [decode.success("")]),
        )
        decode.success(Ended(
          status: int.parse(status) |> result.unwrap(2),
          message: uri.percent_decode(message) |> result.unwrap(message),
        ))
      }
      "eos" | "DOWN" -> decode.success(Lost)
      _ -> decode.success(Other)
    }
  }
  decode.run(message, decoder) |> result.unwrap(Other)
}
