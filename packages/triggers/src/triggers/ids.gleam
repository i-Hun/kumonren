import gleam/bit_array
import gleam/crypto
import gleam/string

pub fn new() -> String {
  crypto.strong_random_bytes(16)
  |> bit_array.base16_encode
  |> string.lowercase
}
