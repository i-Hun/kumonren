//// Operator syntax for the SHA-256 of the reviewed definition.

import gleam/bit_array
import gleam/result
import gleam/string

pub fn digest(text: String) -> Bool {
  string.code_unit_size(text) == 64
  && string.lowercase(text) == text
  && result.is_ok(bit_array.base16_decode(text))
}
