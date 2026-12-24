//// A launcher operation is identified by 16 random bytes. Never admit aliases
//// for the same id or let a malformed finish reach the store.

import gleam/bit_array
import gleam/string

/// Passes a valid id on in lower case. For any other the answer is `False`, and
/// nothing is called.
pub fn handle(
  id: String,
  change: fn(String) -> Result(Bool, error),
) -> Result(Bool, error) {
  case valid(id) {
    True -> change(string.lowercase(id))
    False -> Ok(False)
  }
}

/// Whether it is the hex of exactly 16 bytes, in either case.
pub fn valid(id: String) -> Bool {
  case bit_array.base16_decode(id) {
    Ok(<<_:128>>) -> True
    _ -> False
  }
}
