//// A text of the bot as messages of Telegram. Telegram reads no marks in the
//// text: what is a code block, code or bold is said beside it, so nothing in a
//// text of the model can become a link with another name.

import gleam/list
import gleam/string
import mattermost/parts

/// Telegram takes 4096 units of UTF-16 in one message.
const part_limit = 3500

/// `offset` and `length` count units of UTF-16.
pub type Entity {
  Entity(kind: String, offset: Int, length: Int)
}

pub type Message {
  Message(text: String, entities: List(Entity))
}

/// Lines between fences are a `pre` block. Outside of them, what stands between
/// backticks is `code` and between `**` is `bold`. A message without a letter is
/// left out: Telegram refuses it.
pub fn messages(text: String) -> List(Message) {
  pieces(text)
  |> list.map(message)
  |> list.filter(fn(found) { string.trim(found.text) != "" })
}

/// The text cut as `messages` cuts it, before the marks are read.
pub fn pieces(text: String) -> List(String) {
  parts.split(text, limit: part_limit, size: units)
  |> list.filter(fn(found) { string.trim(found) != "" })
}

/// The length as Telegram counts it.
pub const units = parts.units

/// What was read of a message: its text, the length of it, the entities, the
/// newest first, and the start of an open block.
type Read {
  Read(
    text: String,
    units: Int,
    entities: List(Entity),
    block: BlockStart,
    lines: Int,
  )
}

type BlockStart {
  Outside
  Inside(offset: Int)
}

fn message(part: String) -> Message {
  let read =
    list.fold(
      string.split(part, "\n"),
      Read("", 0, [], Outside, 0),
      fn(read, line) {
        case line, read.block {
          "```", Outside -> {
            // The block starts on the next line.
            let start = case read.lines {
              0 -> 0
              _ -> read.units + 1
            }
            Read(..read, block: Inside(start))
          }
          "```", Inside(offset) -> Read(..close(read, offset), block: Outside)
          _, Inside(_) -> append(read, [#("", line)])
          _, Outside -> append(read, marked(line))
        }
      },
    )
  let read = case read.block {
    Inside(offset) -> close(read, offset)
    Outside -> read
  }
  Message(read.text, list.reverse(read.entities))
}

fn close(read: Read, offset: Int) -> Read {
  case read.units > offset {
    True ->
      Read(..read, entities: [
        Entity("pre", offset, read.units - offset),
        ..read.entities
      ])
    False -> read
  }
}

/// Adds a line made of pieces, each with the kind of its entity or none.
fn append(read: Read, pieces: List(#(String, String))) -> Read {
  let read = case read.lines {
    0 -> read
    _ -> Read(..read, text: read.text <> "\n", units: read.units + 1)
  }
  let read = Read(..read, lines: read.lines + 1)
  use read, #(kind, piece) <- list.fold(pieces, read)
  let length = units(piece)
  let entities = case kind != "" && length > 0 {
    True -> [Entity(kind, read.units, length), ..read.entities]
    False -> read.entities
  }
  Read(..read, text: read.text <> piece, units: read.units + length, entities:)
}

fn marked(line: String) -> List(#(String, String)) {
  let whole = line |> string.drop_start(2) |> string.drop_end(2)
  let bold =
    string.length(line) > 4
    && string.starts_with(line, "**")
    && string.ends_with(line, "**")
    && !string.contains(whole, "**")
  case bold {
    True -> [#("bold", whole)]
    False -> {
      let pieces = string.split(line, "`")
      // Backticks come in pairs, or they are only letters.
      case list.length(pieces) % 2 {
        1 ->
          list.index_map(pieces, fn(piece, index) {
            case index % 2 {
              1 -> [#("code", piece)]
              _ -> emphasised(piece)
            }
          })
          |> list.flatten
        _ -> [#("", line)]
      }
    }
  }
}

/// `**` in pairs is bold.
fn emphasised(piece: String) -> List(#(String, String)) {
  let parts = string.split(piece, "**")
  case list.length(parts) % 2 {
    1 ->
      list.index_map(parts, fn(part, index) {
        case index % 2 {
          1 -> #("bold", part)
          _ -> #("", part)
        }
      })
    _ -> [#("", piece)]
  }
}
