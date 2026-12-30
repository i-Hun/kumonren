//// A launcher operation is identified by 16 random bytes. Never admit aliases
//// for the same id or let a malformed finish reach the store.

import gleam/bit_array
import gleam/option.{type Option, None, Some}
import gleam/string

/// Whether a step changed the stored operations.
pub type Change {
  Changed
  Unchanged
}

/// Only valid ids reach the store, always in lower case.
pub fn parse(id: String) -> Option(String) {
  case bit_array.base16_decode(id) {
    Ok(<<_:128>>) -> Some(string.lowercase(id))
    _ -> None
  }
}
