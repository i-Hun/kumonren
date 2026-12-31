//// The book of `launcher/hosts` as the text that one launcher leaves in the
//// Lease for the next one.

import gleam/bit_array
import gleam/dynamic/decode
import gleam/json.{type Json}
import gleam/result
import launcher/hosts.{type Allowed, type Handed, Handed}

/// Kubernetes takes 256 KiB of annotations. A longer text would keep the Lease.
const most_bytes = 200_000

/// Too many lists for the Lease.
pub type TooLong {
  TooLong
}

pub fn to_text(book: List(Handed)) -> Result(String, TooLong) {
  let text =
    json.array(book, fn(one) {
      let running =
        json.array(one.running, fn(operation) {
          json.object([
            #("allowed", allowed(operation.0)),
            #("until", json.int(operation.1)),
          ])
        })
      json.object([
        #("sandbox", json.string(one.sandbox)),
        #("current", allowed(one.current)),
        #("running", running),
      ])
    })
    |> json.to_string
  case bit_array.byte_size(<<text:utf8>>) > most_bytes {
    True -> Error(TooLong)
    False -> Ok(text)
  }
}

/// Nothing for a text that is none: a sandbox without a list reaches nothing.
pub fn from_text(text: String) -> List(Handed) {
  let allowed = decode.optional(decode.list(decode.string))
  let operation = {
    use allowed <- decode.field("allowed", allowed)
    use until <- decode.field("until", decode.int)
    decode.success(#(allowed, until))
  }
  let one = {
    use sandbox <- decode.field("sandbox", decode.string)
    use current <- decode.field("current", allowed)
    use running <- decode.field("running", decode.list(operation))
    decode.success(Handed(sandbox:, current:, running:))
  }
  json.parse(text, decode.list(one)) |> result.unwrap([])
}

fn allowed(hosts: Allowed) -> Json {
  json.nullable(hosts, json.array(_, json.string))
}
