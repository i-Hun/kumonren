//// Which files a conversation takes, how they are named and told apart. Pure.
//// What a file holds is never looked at.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/list
import gleam/option.{type Option}
import gleam/string

/// Bytes of one file. The table has the same limit.
pub const byte_limit = 10_000_000

/// Bytes of all files of one person, those from their agents too.
pub const person_limit = 1_000_000_000

pub fn has_room(used: Int, bytes: Int) -> Bool {
  used + bytes <= person_limit
}

/// Files of one message.
pub const message_limit = 10

/// Bytes of a name. A file system takes 255 for a name.
const name_limit = 200

/// A file without its content. `turn_id` says which turn gave it to the person;
/// without one the person attached it.
pub type File {
  File(id: String, name: String, bytes: Int, turn_id: Option(String))
}

pub type NewFile {
  NewFile(session_id: String, person_id: String, file: File)
}

/// A copy keeps the id of its source, so that both can go together.
pub fn with_id(new: NewFile, id: String) -> NewFile {
  NewFile(..new, file: File(..new.file, id:))
}

pub type Invalid {
  InvalidName
  Empty
  TooLarge
}

pub fn new_file(
  session_id session_id: String,
  person_id person_id: String,
  turn_id turn_id: Option(String),
  name name: String,
  content content: BitArray,
) -> Result(NewFile, Invalid) {
  let name = clean_name(name)
  let bytes = bit_array.byte_size(content)
  use <- bool.guard(list.contains(["", ".", ".."], name), Error(InvalidName))
  use <- bool.guard(bytes == 0, Error(Empty))
  use <- bool.guard(bytes > byte_limit, Error(TooLarge))
  // Two people may attach the same file to a card, and each keeps their own.
  let origin = case turn_id, string.starts_with(session_id, "card/") {
    option.None, True -> "person/" <> person_id
    _, _ -> option.unwrap(turn_id, "")
  }
  // No name holds the null character, so two files never give one text.
  let whole = string.join([origin, name, digest(content)], "\u{0000}")
  let id = string.slice(digest(<<whole:utf8>>), at_index: 0, length: 32)
  Ok(NewFile(session_id:, person_id:, file: File(id:, name:, bytes:, turn_id:)))
}

/// The last part of a path, on one line, without the characters that hide or
/// turn around what a name says. A long name loses its beginning, so that its
/// extension stays.
pub fn clean_name(name: String) -> String {
  name
  |> string.to_utf_codepoints
  |> list.fold([], fn(kept, point) {
    case string.utf_codepoint_to_int(point) {
      // Both slashes begin a new name.
      0x2F | 0x5C -> []
      code ->
        case is_hidden(code) {
          True -> kept
          False -> [point, ..kept]
        }
    }
  })
  |> list.take(name_limit)
  |> list.reverse
  |> string.from_utf_codepoints
  |> string.trim
  |> within_limit
}

/// Controls, marks of direction, line ends and characters without a width.
fn is_hidden(code: Int) -> Bool {
  code < 0x20
  || { code >= 0x7F && code < 0xA0 }
  || { code >= 0x200B && code <= 0x200F }
  || { code >= 0x2028 && code <= 0x202E }
  || { code >= 0x2060 && code <= 0x206F }
  || code == 0xFEFF
}

fn within_limit(name: String) -> String {
  case string.code_unit_size(name) > name_limit {
    True -> within_limit(string.drop_start(name, 1))
    False -> name
  }
}

fn digest(content: BitArray) -> String {
  crypto.hash(crypto.Sha256, content)
  |> bit_array.base16_encode
  |> string.lowercase
}
