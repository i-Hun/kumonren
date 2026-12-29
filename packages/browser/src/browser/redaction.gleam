//// Keeps a stored password out of the words that the model and the person get.

import gleam/bool
import gleam/int
import gleam/json
import gleam/list
import gleam/string
import gleam/uri

const hidden = "[hidden]"

/// A label or value, which the page script has already cut to the limit: a
/// password that the cut went through is hidden by its start.
pub fn field(text: String, limit: Int, passwords: List(String)) -> String {
  let cut = utf16_length(text) >= limit - 1
  let text = redact(text, passwords)
  let text = case cut {
    True -> hide_cut(text, list.flat_map(passwords, forms))
    False -> text
  }
  string.slice(text, 0, limit)
}

/// The unit in which the page script cuts.
fn utf16_length(text: String) -> Int {
  string.to_utf_codepoints(text)
  |> list.fold(0, fn(units, point) {
    case string.utf_codepoint_to_int(point) > 0xFFFF {
      True -> units + 2
      False -> units + 1
    }
  })
}

/// Fewer characters of a password than this stay.
const cut_start = 3

fn hide_cut(text: String, forms: List(String)) -> String {
  use text, form <- list.fold(forms, text)
  hide_start(text, form, string.length(form) - 1)
}

fn hide_start(text: String, form: String, length: Int) -> String {
  use <- bool.guard(length < cut_start, text)
  let start = string.slice(form, 0, length)
  case string.ends_with(text, start) {
    True -> string.drop_end(text, length) <> hidden
    False -> hide_start(text, form, length - 1)
  }
}

/// The password as it is, as JSON writes it and as an address carries it.
pub fn redact(text: String, passwords: List(String)) -> String {
  use text, form <- list.fold(list.flat_map(passwords, forms), text)
  string.replace(text, form, hidden)
}

fn forms(password: String) -> List(String) {
  let quoted = json.to_string(json.string(password))
  let escaped = string.slice(quoted, 1, string.length(quoted) - 2)
  let encoded = uri.percent_encode(password)
  [password, escaped, encoded, form_encoded(password)]
}

const unescaped =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789*-._"

/// As a form with the method `get` writes a value into the address.
fn form_encoded(value: String) -> String {
  string.to_graphemes(value)
  |> list.map(fn(character) {
    case character == " ", string.contains(unescaped, character) {
      True, _ -> "+"
      False, True -> character
      False, False -> percent_bytes(<<character:utf8>>, "")
    }
  })
  |> string.concat
}

fn percent_bytes(bytes: BitArray, written: String) -> String {
  case bytes {
    <<byte, rest:bits>> -> {
      let hex = int.to_base16(byte) |> string.pad_start(2, "0")
      percent_bytes(rest, written <> "%" <> hex)
    }
    _ -> written
  }
}
