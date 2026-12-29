//// A pasted text is one message, whatever lines it has. A terminal that was
//// asked to marks where the text begins and ends (bracketed paste).

import cli/chat_screen.{type Input, Closed, Typed}
import ffi
import gleam/bool
import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/string

const begins = "\u{1b}[200~"

const ends = "\u{1b}[201~"

/// The person types nothing more.
pub type NoLine {
  NoLine
}

/// Runs the chat with the marks on. A redirected input has none.
pub fn marked(chat: fn() -> a) -> a {
  use <- bool.lazy_guard(ffi.redirected_input(), chat)
  // Without the marks each line is a message, as before.
  let _ = ffi.write_terminal("\u{1b}[?2004h")
  let left = chat()
  let _ = ffi.write_terminal("\u{1b}[?2004l")
  left
}

/// Sends what the person types, a line at a time and a paste at once, until
/// `line` has no more.
pub fn read(line: fn() -> Result(String, NoLine), to: Subject(Input)) -> Nil {
  collect(line, to, [])
}

/// `open` holds the lines of a paste that goes on, the last one first.
fn collect(
  line: fn() -> Result(String, NoLine),
  to: Subject(Input),
  open: List(String),
) -> Nil {
  case line() {
    Ok(text) -> {
      let lines = [text, ..open]
      case in_paste(text, open != []) {
        True -> collect(line, to, lines)
        False -> {
          process.send(to, Typed(joined(lines)))
          collect(line, to, [])
        }
      }
    }
    Error(NoLine) -> {
      use <- bool.lazy_guard(open == [], fn() { process.send(to, Closed) })
      process.send(to, Typed(joined(open)))
      process.send(to, Closed)
    }
  }
}

/// Whether a paste still goes on after this line.
fn in_paste(line: String, before: Bool) -> Bool {
  case list.last(string.split(line, begins)), string.contains(line, begins) {
    Ok(rest), True -> !string.contains(rest, ends)
    _, _ -> before && !string.contains(line, ends)
  }
}

fn joined(lines: List(String)) -> String {
  list.reverse(lines)
  |> string.join("\n")
  |> string.replace(begins, "")
  |> string.replace(ends, "")
  |> string.trim
}
