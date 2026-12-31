//// Where a text names the bot.

import gleam/list
import gleam/string

/// Whether the text names `@name` itself, not a longer or another name.
pub fn mentions(text: String, name: String) -> Bool {
  case cut(text, name) {
    [_] -> False
    _ -> True
  }
}

pub fn without_mention(text: String, name: String) -> String {
  cut(text, name) |> string.concat |> string.trim
}

/// The text between the mentions of `name`.
fn cut(text: String, name: String) -> List(String) {
  let letters = string.to_graphemes(text)
  let wanted = string.to_graphemes("@" <> string.lowercase(name))
  split(letters, wanted, "", "", [])
}

fn split(
  rest: List(String),
  wanted: List(String),
  before: String,
  piece: String,
  pieces: List(String),
) -> List(String) {
  case rest {
    [] -> list.reverse([piece, ..pieces])
    [letter, ..others] -> {
      let length = list.length(wanted)
      let found =
        { before == "" || !is_name_letter(before) && before != "." }
        && list.map(list.take(rest, length), string.lowercase) == wanted
        && ends(list.drop(rest, length))
      case found {
        True ->
          split(list.drop(rest, length), wanted, "x", "", [piece, ..pieces])
        False -> split(others, wanted, letter, piece <> letter, pieces)
      }
    }
  }
}

/// A dot ends a name only when no letter of a name follows it.
fn ends(after: List(String)) -> Bool {
  case after {
    [] -> True
    [".", next, ..] -> !is_name_letter(next)
    [next, ..] -> !is_name_letter(next)
  }
}

fn is_name_letter(letter: String) -> Bool {
  string.contains(
    "abcdefghijklmnopqrstuvwxyz0123456789_-@",
    string.lowercase(letter),
  )
}
