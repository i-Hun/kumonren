//// What a conversation is called: by its person, or by its first message. Pure.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string

/// In characters of the database, so that one on the screen cannot be long.
const limit = 200

/// The longest title from a message, with the ellipsis.
const message_limit = 80

const ellipsis = "…"

/// One line that a person gave. Only `new` can build one.
pub opaque type Title {
  Title(text: String)
}

pub fn new(text: String) -> Option(Title) {
  let text = string.trim(text)
  let characters = codes(text)
  use <- bool.guard(list.length(characters) > limit, None)
  use <- bool.guard(list.any(characters, is_control), None)
  use <- bool.guard(!list.any(characters, is_visible), None)
  Some(Title(text))
}

pub fn text(title: Title) -> String {
  title.text
}

/// The first line of the message that shows something, or an ellipsis. A
/// message of files alone is called by the name of the first one.
pub fn of_message(text: String) -> String {
  let line =
    string.to_utf_codepoints(text)
    |> list.drop_while(fn(character) { !is_visible(code(character)) })
    |> list.take_while(fn(character) { !ends_line(code(character)) })
    |> list.map(fn(character) {
      case is_blank(code(character)) {
        True -> " "
        False -> string.from_utf_codepoints([character])
      }
    })
    |> string.concat
    |> string.split(" ")
    |> list.filter(fn(word) { word != "" })
    |> string.join(" ")
    |> file_name
  case line {
    "" -> ellipsis
    _ ->
      case string.length(line) > message_limit {
        True ->
          string.slice(line, 0, message_limit - 1)
          |> string.trim_end
          |> string.append(ellipsis)
        False -> line
      }
  }
}

/// The line that the hub writes for an attached file, or the line as it is.
fn file_name(line: String) -> String {
  case line {
    "[attached file " <> rest ->
      case string.split_once(rest, ": ") {
        Ok(#(_, named)) ->
          case list.reverse(string.split(named, ", ")) {
            [size, ..name] ->
              case string.ends_with(size, " bytes]") && name != [] {
                True -> list.reverse(name) |> string.join(", ")
                False -> line
              }
            [] -> line
          }
        Error(Nil) -> line
      }
    _ -> line
  }
}

fn codes(text: String) -> List(Int) {
  string.to_utf_codepoints(text) |> list.map(code)
}

fn code(character: UtfCodepoint) -> Int {
  string.utf_codepoint_to_int(character)
}

/// Also the separators of lines and paragraphs, and what turns the direction of
/// the text after it.
fn is_control(code: Int) -> Bool {
  code < 0x20
  || code >= 0x7F
  && code < 0xA0
  || code >= 0x2028
  && code <= 0x202E
  || code >= 0x2066
  && code <= 0x2069
}

fn ends_line(code: Int) -> Bool {
  code >= 0x0A
  && code <= 0x0D
  || code == 0x85
  || code == 0x2028
  || code == 0x2029
}

fn is_blank(code: Int) -> Bool {
  is_control(code)
  || code >= 0x2000
  && code <= 0x200A
  || list.contains([0x20, 0xA0, 0x1680, 0x202F, 0x205F, 0x3000], code)
}

/// Neither a space nor a mark without a width.
fn is_visible(code: Int) -> Bool {
  !is_blank(code)
  && !list.contains([0x200B, 0x200E, 0x200F, 0x2060, 0xFEFF], code)
}
