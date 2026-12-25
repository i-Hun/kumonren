//// Text between Slack and the bot.

import gleam/list
import gleam/result
import gleam/string

/// `&`, `<` and `>` are how Slack writes links and mentions. Escaped, the text
/// has none.
pub fn escape(text: String) -> String {
  text
  |> string.replace("&", "&amp;")
  |> string.replace("<", "&lt;")
  |> string.replace(">", "&gt;")
}

/// What the person wrote, from the text that Slack delivers.
pub fn plain(text: String) -> String {
  let parts = case string.split(text, "<") {
    [] -> ""
    [first, ..rest] ->
      list.fold(rest, first, fn(done, part) {
        case string.split_once(part, ">") {
          Ok(#(inner, after)) -> done <> marked(inner) <> after
          Error(Nil) -> done <> "<" <> part
        }
      })
  }
  parts
  |> string.replace("&lt;", "<")
  |> string.replace("&gt;", ">")
  |> string.replace("&amp;", "&")
}

/// What stands between `<` and `>`: a mention or a link, `address|shown`.
fn marked(inner: String) -> String {
  let #(address, shown) =
    string.split_once(inner, "|") |> result.unwrap(#(inner, ""))
  case address, shown {
    "#" <> _, "" | "@" <> _, "" -> address
    "#" <> _, _ -> "#" <> shown
    "@" <> _, _ -> "@" <> shown
    "!" <> word, "" -> "@" <> word
    "!" <> _, _ -> shown
    "mailto:" <> mail, "" -> mail
    _, "" -> address
    _, _ ->
      case
        address == shown
        || address == "mailto:" <> shown
        || address == "http://" <> shown
      {
        True -> shown
        False -> shown <> " (" <> address <> ")"
      }
  }
}

/// A part of a long text that Slack takes as one message. A longer one it cuts
/// itself, which would leave the end of a code block outside of it.
const part_limit = 3500

/// The text in messages of at most `part_limit` characters before escaping. A
/// code block that does not fit is closed and opened again.
pub fn parts(text: String) -> List(String) {
  string.split(text, "\n")
  |> list.flat_map(short_lines)
  |> list.fold(Parts([], [], 0, False), add)
  |> finish
}

/// The lines of the message that is being filled are the newest first.
type Parts {
  Parts(done: List(String), lines: List(String), size: Int, in_code: Bool)
}

const fence = "```"

fn short_lines(line: String) -> List(String) {
  case string.length(line) > part_limit - 10 {
    False -> [line]
    True -> [
      string.slice(line, 0, part_limit - 10),
      ..short_lines(string.drop_start(line, part_limit - 10))
    ]
  }
}

fn add(parts: Parts, line: String) -> Parts {
  let size = string.length(line) + 1
  // Room for the fence that closes the block.
  let full = parts.size + size + 4 > part_limit && parts.lines != []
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
