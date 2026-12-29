//// The ids of the tool calls of a turn. Models choose them.

import gleam/bit_array
import gleam/string

pub const id_limit = 256

/// 1 to 256 bytes without the zero character.
pub fn valid(id: String) -> Bool {
  id != ""
  && bit_array.byte_size(<<id:utf8>>) <= id_limit
  && !string.contains(id, "\u{0000}")
}
