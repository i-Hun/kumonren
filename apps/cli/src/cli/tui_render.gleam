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

const least_columns = 24

pub fn usable(size: Size) -> Bool {
  size.rows >= 6 && size.columns >= least_columns
}

pub fn page(size: Size) -> Int {
  int.max(1, size.rows - 4)
}

/// Where a question of `rows` rows opens, in rows from the newest; the caller
/// clamps it. A longer one than the page is read from its first row, and the
/// rows before it can say why the last answer was not sent. A shorter one gets
/// only as many of them as leave all of it on the screen.
pub fn question_offset(size: Size, rows: Int) -> Int {
  let page = page(size)
  let before = int.min(2, page / 4)
  let before = case rows > page {
    True -> before
    False -> int.min(before, page - rows)
  }
  rows + before - page
}

/// Lines of text, newest first, each as the rows that hold it, newest first.
/// A row leaves nothing out, so a line can be wrapped again from its rows.
pub opaque type Buffer {
  Buffer(columns: Int, complete: List(List(String)), tail: List(String))
}

/// Older lines than these are dropped; a line is never shortened.
pub const kept_lines = 2000

pub fn empty(size: Size) -> Buffer {
  Buffer(width(size), [], [""])
}

/// Leave the terminal's final column unused. A window too narrow for a frame
/// shows no rows.
fn width(size: Size) -> Int {
  int.max(size.columns, least_columns) - 1
}

pub fn rows(buffer: Buffer) -> List(String) {
  case buffer.tail {
    [""] -> list.flatten(buffer.complete)
    tail -> list.flatten([tail, ..buffer.complete])
  }
}

pub fn append(buffer: Buffer, text: String) -> Buffer {
  let Buffer(columns:, complete:, tail:) = buffer
  // Only the last row can change, so a long reply is not wrapped anew.
  let #(row, earlier) = case tail {
    [] -> #("", [])
    [row, ..earlier] -> #(row, earlier)
  }
  case string.split(text, "\n") {
    [] -> buffer
    [first, ..rest] -> {
      let tail = list.append(wrap(row <> first, columns), earlier)
      collect(columns, complete, tail, rest)
    }
  }
}

fn collect(
  columns: Int,
  complete: List(List(String)),
  tail: List(String),
  rest: List(String),
) -> Buffer {
  case rest {
    [] -> Buffer(columns, list.take(complete, kept_lines), tail)
    [next, ..rest] ->
      collect(columns, [tail, ..complete], wrap(next, columns), rest)
  }
}

pub fn resize(buffer: Buffer, size: Size) -> Buffer {
  let columns = width(size)
  let again = fn(rows) { wrap(string.concat(list.reverse(rows)), columns) }
  case columns == buffer.columns {
    True -> buffer
    False ->
      Buffer(columns, list.map(buffer.complete, again), again(buffer.tail))
  }
}

/// The rows of one line, newest first. Together they hold all its visible text.
fn wrap(line: String, columns: Int) -> List(String) {
  let #(rows, row, _) =
    string.to_graphemes(line)
    |> list.flat_map(cells(_, columns))
    |> list.fold(#([], [], columns), fn(wrapped, cell) {
      let #(rows, row, left) = wrapped
      let #(text, width) = cell
      case width <= left {
        True -> #(rows, [text, ..row], left - width)
        False -> #([joined(row), ..rows], [text], columns - width)
      }
    })
  [joined(row), ..rows]
}

/// Marks stay with their letter, unless together they are wider than a row.
fn cells(grapheme: String, columns: Int) -> List(#(String, Int)) {
  let parts =
    string.to_utf_codepoints(grapheme)
    |> list.filter_map(fn(point) {
      let code = string.utf_codepoint_to_int(point)
      case visible(code) {
        True -> Ok(#(string.from_utf_codepoints([point]), reserved(code)))
        False -> Error(Nil)
      }
    })
  let width = list.fold(parts, 0, fn(sum, part) { sum + part.1 })
  case parts {
    [_, _, ..] if width <= columns -> [
      #(string.concat(list.map(parts, fn(part) { part.0 })), width),
    ]
    _ -> parts
  }
}

fn joined(reversed: List(String)) -> String {
  reversed |> list.reverse |> string.concat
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

/// No character below U+1100 is wide. From there on two cells are reserved for
/// each code point, to avoid relying on a terminal's emoji rules.
fn reserved(code: Int) -> Int {
  case code < 0x1100 {
    True -> 1
    False -> 2
  }
}

/// For a label of one row. Text that must be read in full is wrapped instead.
pub fn clip(text: String, columns: Int) -> String {
  clipping(<<text:utf8>>, columns, [])
}

fn clipping(text: BitArray, left: Int, kept: List(#(String, Int))) -> String {
  case text {
    <<code:utf8_codepoint, rest:bits>> -> {
      let value = string.utf_codepoint_to_int(code)
      case visible(value) {
        False -> clipping(rest, left, kept)
        True -> {
          let width = reserved(value)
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
    _ -> text_of(kept)
  }
}

fn ellipsis(left: Int, kept: List(#(String, Int))) -> String {
  case left, kept {
    left, _ if left >= 2 -> text_of(kept) <> "…"
    _, [#(_, width), ..rest] -> ellipsis(left + width, rest)
    _, [] -> ""
  }
}

fn text_of(kept: List(#(String, Int))) -> String {
  joined(list.map(kept, fn(token) { token.0 }))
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
        position(list.length(newest), offset, height)
          <> "/list /open /new /cards /chat /quit",
      ]
      list.append(header, body)
      |> list.index_map(fn(text, index) { row(size, index + 1, text) })
      |> list.append([row(size, size.rows - 1, prompt), input(size, draft)])
      |> string.concat
    }
  }
}

/// Says that there is more to read than the rows on the screen.
fn position(all: Int, offset: Int, height: Int) -> String {
  case all > height {
    False -> ""
    True -> {
      let last = all - offset
      let first = int.max(1, last - height + 1)
      "Rows "
      <> int.to_string(first)
      <> "-"
      <> int.to_string(last)
      <> " of "
      <> int.to_string(all)
      <> " | "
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
