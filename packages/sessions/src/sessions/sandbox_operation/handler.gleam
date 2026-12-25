//// A launcher operation is identified by 16 random bytes. Never admit aliases
//// for the same id or let a malformed finish reach the store.

import gleam/bit_array
import gleam/string

/// Whether a step changed the stored operations.
pub type Change {
  Changed
  Unchanged
}

/// Passes a valid id on in lower case. For any other the answer is `Unchanged`,
/// and nothing is called.
pub fn handle(
  id: String,
  change: fn(String) -> Result(Change, error),
) -> Result(Change, error) {
  with_id(id, fn() { Ok(Unchanged) }, change)
}

/// Admission and withdrawal must also record a refusal for an invalid id.
pub fn with_id(
  id: String,
  invalid: fn() -> Result(outcome, error),
  decide: fn(String) -> Result(outcome, error),
) -> Result(outcome, error) {
  case bit_array.base16_decode(id) {
    Ok(<<_:128>>) -> decide(string.lowercase(id))
    _ -> invalid()
  }
}
