//// Parts of a text by bytes that never split a character. Pure.

import gleam/bit_array
import gleam/int
import gleam/result

/// Bytes, not characters.
pub fn size(text: String) -> Int {
  bit_array.byte_size(bit_array.from_string(text))
}

/// The longest beginning of the text within `bytes`.
pub fn head(text: String, bytes: Int) -> String {
  let data = bit_array.from_string(text)
  cut_head(data, int.clamp(bytes, min: 0, max: bit_array.byte_size(data)))
}

/// The longest end of the text within `bytes`.
pub fn tail(text: String, bytes: Int) -> String {
  let data = bit_array.from_string(text)
  cut_tail(data, int.clamp(bytes, min: 0, max: bit_array.byte_size(data)))
}

/// A place in the middle of a character or outside the text.
pub type NoBorder {
  NoBorder(offset: Int)
}

/// The text after the first `offset` bytes.
pub fn from(text: String, offset: Int) -> Result(String, NoBorder) {
  let left = size(text) - offset
  let rest = tail(text, left)
  case offset >= 0 && size(rest) == left {
    True -> Ok(rest)
    False -> Error(NoBorder(offset:))
  }
}

/// A character has at most four bytes, so this repeats at most three times.
fn cut_head(data: BitArray, bytes: Int) -> String {
  case slice(data, 0, bytes) {
    Ok(text) -> text
    Error(SplitCharacter) if bytes > 0 -> cut_head(data, bytes - 1)
    Error(SplitCharacter) -> ""
  }
}

fn cut_tail(data: BitArray, bytes: Int) -> String {
  case slice(data, bit_array.byte_size(data) - bytes, bytes) {
    Ok(text) -> text
    Error(SplitCharacter) if bytes > 0 -> cut_tail(data, bytes - 1)
    Error(SplitCharacter) -> ""
  }
}

type SplitCharacter {
  SplitCharacter
}

fn slice(data: BitArray, at: Int, take: Int) -> Result(String, SplitCharacter) {
  bit_array.slice(data, at, take)
  |> result.try(bit_array.to_string)
  |> result.replace_error(SplitCharacter)
}
