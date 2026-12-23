//// A launcher operation is identified by 16 random bytes. Never admit aliases
//// for the same id or let a malformed finish reach the store.

import gleam/bit_array
import gleam/string

pub fn handle(
  id: String,
  change: fn(String) -> Result(Bool, error),
) -> Result(Bool, error) {
  case bit_array.base16_decode(id) {
    Ok(<<_:128>>) -> change(string.lowercase(id))
    _ -> Ok(False)
  }
}
