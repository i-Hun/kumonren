//// How objects are named. Pure.

import gleam/bit_array
import gleam/crypto
import gleam/list
import gleam/string

/// The digest of the content, so that a copy can be checked by its name alone,
/// and random bytes: the same content sent twice makes two objects, and each has
/// its own fate.
pub fn name(content: BitArray, random: BitArray) -> String {
  digest(content) <> "-" <> hex(random)
}

/// Whether it could be a name of ours.
pub fn is_name(text: String) -> Bool {
  case string.split_once(text, "-") {
    Ok(#(digest, random)) ->
      string.length(digest) == 64
      && string.length(random) == 32
      && {
        use letter <- list.all(string.to_graphemes(digest <> random))
        string.contains("0123456789abcdef", letter)
      }
    Error(Nil) -> False
  }
}

/// Whether the content is the one that was named so.
pub fn is_content(name: String, content: BitArray) -> Bool {
  string.starts_with(name, digest(content) <> "-")
}

/// SHA-256 as text.
pub fn digest(content: BitArray) -> String {
  crypto.hash(crypto.Sha256, content) |> hex
}

/// In small letters.
pub fn hex(bytes: BitArray) -> String {
  bit_array.base16_encode(bytes) |> string.lowercase
}
