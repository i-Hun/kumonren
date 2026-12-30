//// Binds stored calls to their original action and route.

import gleam/bit_array
import gleam/crypto
import gleam/int
import gleam/string

/// The size keeps two different pairs from giving the same text.
pub fn action(tool: String, arguments: String) -> String {
  let size = bit_array.byte_size(<<tool:utf8>>)
  let text = int.to_string(size) <> ":" <> tool <> arguments
  crypto.hash(crypto.Sha256, <<text:utf8>>)
  |> bit_array.base16_encode
  |> string.lowercase
}

pub fn route(place: String) -> String {
  crypto.hash(crypto.Sha256, <<place:utf8>>) |> bit_array.base16_encode
}
