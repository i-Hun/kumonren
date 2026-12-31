//// A long text of the bot in messages that a chat takes.

import gleam/bool
import gleam/list
import gleam/string

/// The text in messages of at most `limit`, measured by `size`. A code block
/// that does not fit is closed and opened again.
pub fn split(
  text: String,
  limit limit: Int,
  size size: fn(String) -> Int,
) -> List(String) {
  // A part is cut no further when it is split again.
  use <- bool.guard(size(text) <= limit, [text])
  let room = limit - 10
  string.split(text, "\n")
  |> list.flat_map(short_lines(_, room, size))
  |> list.fold(Parts([], [], 0, False), fn(parts, line) {
    add(parts, line, limit, size(line) + 1)
  })
  |> finish
}

/// The lines of the message that is being filled are the newest first.
type Parts {
  Parts(done: List(String), lines: List(String), size: Int, in_code: Bool)
}

const fence = "```"

fn short_lines(
  line: String,
  room: Int,
  size: fn(String) -> Int,
) -> List(String) {
  case size(line) > room {
    False -> [line]
    True -> {
      let #(done, last, _) =
        list.fold(string.to_graphemes(line), #([], "", 0), fn(cut, letter) {
          let #(done, last, filled) = cut
          let more = size(letter)
          case filled + more > room && last != "" {
            True -> #([last, ..done], letter, more)
            False -> #(done, last <> letter, filled + more)
          }
        })
      list.reverse([last, ..done])
    }
  }
}

fn add(parts: Parts, line: String, limit: Int, size: Int) -> Parts {
  // Room for the fence that closes the block.
  let full = parts.size + size + 4 > limit && parts.lines != []
  let parts = case full {
    False -> parts
    True ->
      case parts.in_code {
        True -> Parts(..parts, done: close(parts), lines: [fence], size: 4)
        False -> Parts(..parts, done: close(parts), lines: [], size: 0)
      }
  }
  let in_code = case line == fence {
    True -> !parts.in_code
    False -> parts.in_code
  }
  Parts(
    ..parts,
    lines: [line, ..parts.lines],
    size: parts.size + size,
    in_code:,
  )
}

fn close(parts: Parts) -> List(String) {
  let lines = case parts.in_code {
    True -> [fence, ..parts.lines]
    False -> parts.lines
  }
  [string.join(list.reverse(lines), "\n"), ..parts.done]
}

fn finish(parts: Parts) -> List(String) {
  list.reverse(close(Parts(..parts, in_code: False)))
}

/// The length in units of UTF-16.
pub fn units(text: String) -> Int {
  string.to_utf_codepoints(text)
  |> list.fold(0, fn(sum, point) {
    case string.utf_codepoint_to_int(point) >= 0x10000 {
      True -> sum + 2
      False -> sum + 1
    }
  })
}

/// Each message of a text with the buttons below it: the last one has them.
pub fn with_buttons(
  messages: List(message),
  buttons: List(button),
) -> List(#(message, List(button))) {
  let last = list.length(messages) - 1
  use message, index <- list.index_map(messages)
  case index == last {
    True -> #(message, buttons)
    False -> #(message, [])
  }
}
