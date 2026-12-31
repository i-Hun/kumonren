//// The lists of `launcher/hosts` as the text that one launcher leaves in the
//// Lease for the next one.

import gleam/bit_array
import gleam/dict
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/result
import launcher/hosts.{type Allowed}

/// Kubernetes takes 256 KiB of annotations. A longer text would keep the Lease.
const most_bytes = 200_000

/// Too many lists for the Lease.
pub type TooLong {
  TooLong
}

pub fn to_text(lists: List(#(String, Allowed))) -> Result(String, TooLong) {
  let text =
    list.map(lists, fn(one) {
      #(one.0, json.nullable(one.1, json.array(_, json.string)))
    })
    |> json.object
    |> json.to_string
  case bit_array.byte_size(<<text:utf8>>) > most_bytes {
    True -> Error(TooLong)
    False -> Ok(text)
  }
}

/// Nothing for a text that is none: a sandbox without a list reaches nothing.
pub fn from_text(text: String) -> List(#(String, Allowed)) {
  json.parse(
    text,
    decode.dict(decode.string, decode.optional(decode.list(decode.string))),
  )
  |> result.map(dict.to_list)
  |> result.unwrap([])
}
