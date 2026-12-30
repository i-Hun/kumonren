//// An ANSI frame with fixed header, viewport, and input rows. Only the row
//// coordinates and literals enter the ANSI packets; text stays in the cells.

import gleam/int
import gleam/list
import gleam/string

pub opaque type Size {
  Size(rows: Int, columns: Int)
}

pub fn size(rows: Int, columns: Int) -> Size {
  Size(int.clamp(rows, 1, 40), int.clamp(columns, 1, 120))
}

pub fn usable(size: Size) -> Bool {
  size.rows >= 6 && size.columns >= 24
}

pub fn page(size: Size) -> Int {
  int.max(1, size.rows - 4)
}

pub opaque type Buffer {
  Buffer(complete: List(String), tail: String)
}

const kept_rows = 120

pub fn empty() -> Buffer {
  Buffer([], "")
}

pub fn rows(buffer: Buffer) -> List(String) {
  case buffer.tail {
    "" -> buffer.complete
    tail -> [tail, ..buffer.complete]
  }
}

pub fn append(buffer: Buffer, text: String) -> Buffer {
  let chunk = string.slice(text, 0, 4096)
  let chunk = case string.code_unit_size(chunk) < string.code_unit_size(text) {
    True -> {
      case string.ends_with(text, "\n") {
        True -> chunk <> "…\n"
        False -> chunk <> "…"
      }
    }
    False -> chunk
  }
  case string.split(chunk, "\n") {
    [] -> buffer
    [first, ..rest] ->
      collect(buffer.complete, clip(buffer.tail <> first, 512), rest)
  }
}

fn collect(complete: List(String), tail: String, rest: List(String)) -> Buffer {
  case rest {
    [] -> Buffer(list.take(complete, kept_rows), tail)
    [next, ..rest] -> collect([tail, ..complete], clip(next, 512), rest)
  }
}

/// Controls and bidi formatting can neither move the cursor nor form a label.
pub fn visible(code: Int) -> Bool {
  code >= 32
  && !{ code >= 127 && code <= 159 }
  && code != 0x061C
  && !{ code >= 0x200E && code <= 0x200F }
  && !{ code >= 0x2028 && code <= 0x202E }
  && !{ code >= 0x2066 && code <= 0x2069 }
}

/// Reserve two cells per non-ASCII code point to avoid relying on a terminal's
/// ambiguous-width or emoji rules. Leave the terminal's final column unused.
pub fn clip(text: String, columns: Int) -> String {
  clipping(<<text:utf8>>, columns, [])
}

fn clipping(text: BitArray, left: Int, kept: List(#(String, Int))) -> String {
  case text {
    <<code:utf8_codepoint, rest:bits>> -> {
      let value = string.utf_codepoint_to_int(code)
      case visible(value), value < 127 {
        False, _ -> clipping(rest, left, kept)
        True, ascii -> {
          let width = case ascii {
            True -> 1
            False -> 2
          }
          case left >= width {
            True ->
              clipping(rest, left - width, [
                #(string.from_utf_codepoints([code]), width),
                ..kept
              ])
            False -> ellipsis(left, kept)
          }
        }
      }
    }
    _ -> joined(kept)
  }
}

fn ellipsis(left: Int, kept: List(#(String, Int))) -> String {
  case left, kept {
    left, _ if left >= 2 -> joined(kept) <> "…"
    _, [#(_, width), ..rest] -> ellipsis(left + width, rest)
    _, [] -> ""
  }
}

fn joined(kept: List(#(String, Int))) -> String {
  list.fold(kept, [], fn(parts, token) { [token.0, ..parts] }) |> string.concat
}

pub fn frame(
  size: Size,
  title: String,
  newest: List(String),
  offset: Int,
  prompt: String,
  draft: String,
) -> String {
  case usable(size) {
    False -> row(size, 1, "Resize terminal")
    True -> {
      let height = page(size)
      let page =
        newest |> list.drop(offset) |> list.take(height) |> list.reverse
      let blank = list.repeat("", height - list.length(page))
      let body = list.append(page, blank)
      let header = [
        "Kumonren | " <> title,
        "/list /open /new /cards /chat /quit",
      ]
      list.append(header, body)
      |> list.index_map(fn(text, index) { row(size, index + 1, text) })
      |> list.append([row(size, size.rows - 1, prompt), input(size, draft)])
      |> string.concat
    }
  }
}

fn input(size: Size, draft: String) -> String {
  case usable(size) {
    False -> ""
    True -> row(size, size.rows, "> " <> draft)
  }
}

fn row(size: Size, number: Int, text: String) -> String {
  "\u{1b}["
  <> int.to_string(number)
  <> ";1H"
  <> clip(text, size.columns - 1)
  <> "\u{1b}[K"
}
