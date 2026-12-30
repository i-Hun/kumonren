//// Stable content identities, independent of forge archive compression.

import gleam/bit_array
import gleam/crypto
import gleam/json
import gleam/string

pub fn digest(bytes: BitArray) -> String {
  crypto.hash(crypto.Sha256, bytes)
  |> bit_array.base16_encode
  |> string.lowercase
}

pub fn hash(fields: List(String)) -> String {
  json.array(fields, json.string)
  |> json.to_string
  |> bit_array.from_string
  |> digest
}

pub fn hex(text: String, length: Int) -> Bool {
  string.code_unit_size(text) == length && hexadecimal(<<text:utf8>>)
}

fn hexadecimal(bytes: BitArray) -> Bool {
  case bytes {
    <<>> -> True
    <<byte, tail:bytes>>
      if { byte >= 48 && byte <= 57 } || { byte >= 97 && byte <= 102 }
    -> hexadecimal(tail)
    _ -> False
  }
}
