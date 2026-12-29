//// Rules of the document hub. Pure: no database, clock, network or process.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/list
import gleam/string

/// The MCP tool that reads a document. The only tool of this module.
pub const read_tool = "atlas.read"

const name_limit = 128

const turn_id_limit = 64

const name_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_."

const turn_id_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_"

/// A document name that passed every rule.
pub opaque type Name {
  Name(value: String)
}

/// A turn id that passed every rule. It was taken from a verified token.
pub opaque type TurnId {
  TurnId(value: String)
}

/// Which text breaks its rule. The text itself is not told.
pub type Invalid {
  InvalidName
  InvalidTurnId
}

/// What the store holds after an add attempt.
pub type Stored {
  /// The document is new.
  Inserted
  /// The name was taken. This is the digest stored under it.
  Present(sha256: String)
}

/// The digest of the body, and whether this call stored it.
pub type Receipt {
  Added(sha256: String)
  AlreadyThere(sha256: String)
}

/// 1 to 128 letters, digits, `-`, `_` and `.`, with no dot at the start.
pub fn name(value: String) -> Result(Name, Invalid) {
  let characters = string.to_graphemes(value)
  let length = list.length(characters)
  use <- bool.guard(length < 1 || length > name_limit, Error(InvalidName))
  use <- bool.guard(
    !list.all(characters, fn(character) {
      string.contains(name_characters, character)
    }),
    Error(InvalidName),
  )
  use <- bool.guard(string.starts_with(value, "."), Error(InvalidName))
  Ok(Name(value))
}

/// 1 to 64 letters, digits, `-` and `_`.
pub fn turn_id(value: String) -> Result(TurnId, Invalid) {
  let characters = string.to_graphemes(value)
  let length = list.length(characters)
  use <- bool.guard(length < 1 || length > turn_id_limit, Error(InvalidTurnId))
  use <- bool.guard(
    !list.all(characters, fn(character) {
      string.contains(turn_id_characters, character)
    }),
    Error(InvalidTurnId),
  )
  Ok(TurnId(value))
}

/// The checked text.
pub fn name_value(name: Name) -> String {
  name.value
}

/// The checked text.
pub fn turn_id_value(turn: TurnId) -> String {
  turn.value
}

/// Lower-case hex of sha256 over the UTF-8 body.
pub fn digest(body: String) -> String {
  crypto.hash(crypto.Sha256, bit_array.from_string(body))
  |> bit_array.base16_encode
  |> string.lowercase
}

/// The name holds another body, the one with this digest.
pub type NameTaken {
  NameTaken(sha256: String)
}

/// A name belongs to one body. The same body is a replay; another body is
/// refused.
pub fn receipt(sha256: String, stored: Stored) -> Result(Receipt, NameTaken) {
  case stored {
    Inserted -> Ok(Added(sha256))
    Present(present) if present == sha256 -> Ok(AlreadyThere(sha256))
    Present(present) -> Error(NameTaken(present))
  }
}
