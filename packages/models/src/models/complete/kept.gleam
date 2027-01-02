//// What the hub keeps of a reply so that the same model can think on from it:
//// the blocks of its reasoning as the provider gave them, and where they
//// stood. It travels as one text in the place of the reasoning. Nobody reads
//// the blocks here. Pure.
////
//// A provider takes a block back only behind the very input that it was
//// written for. So the text holds a digest of that input, and a block whose
//// input has changed since, or is now for another model, is left out.

import gleam/bit_array
import gleam/bool
import gleam/dynamic/decode.{type Decoder}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import models/domain
import models/input

/// No model thinks in these words.
const mark = "kept:1:"

/// A longer last message is one of the history and comes again by itself.
const after_limit = 1024

/// One part of a reply, in the order of the reply.
pub type Part {
  Thought(block: Json)
  /// `phase` is a word of the provider about the text, "" without one.
  Wrote(text: String, phase: String)
  Called(input.ToolCall)
}

/// What stands before a reply: its digest, and the text of the last message.
pub type Before {
  Before(digest: String, last: String)
}

pub opaque type Kept {
  Kept(before: Before, places: List(Place))
}

/// The text and the calls are in the reply itself.
type Place {
  Block(Json)
  Text(bytes: Int, phase: String)
  Call
}

pub fn is_kept(reasoning: String) -> Bool {
  string.starts_with(reasoning, mark)
}

/// "" when there is nothing to keep. A last message that the history does not
/// have, such as a status line, has to stand in its place again.
pub fn write(before: Before, parts: List(Part)) -> String {
  let last = case string.code_unit_size(before.last) > after_limit {
    True -> ""
    False -> before.last
  }
  let bare =
    list.all(parts, fn(part) {
      case part {
        Thought(_) -> False
        Wrote(phase:, ..) -> phase == ""
        Called(_) -> True
      }
    })
  use <- bool.guard(bare && last == "", "")
  mark
  <> json.to_string(
    json.object([
      #("digest", json.string(before.digest)),
      #("last", json.string(last)),
      #("parts", json.array(parts, place_json)),
    ]),
  )
}

fn place_json(part: Part) -> Json {
  case part {
    Thought(block:) -> json.object([#("block", block)])
    Wrote(text:, phase:) ->
      json.object([
        #("bytes", json.int(string.code_unit_size(text))),
        #("phase", json.string(phase)),
      ])
    Called(_) -> json.object([])
  }
}

pub fn read(reasoning: String) -> Option(Kept) {
  use <- bool.guard(!is_kept(reasoning), None)
  let decoder = {
    use digest <- decode.field("digest", decode.string)
    use last <- decode.field("last", decode.string)
    use places <- decode.field("parts", decode.list(place_decoder()))
    decode.success(Kept(Before(digest:, last:), places))
  }
  string.drop_start(reasoning, string.length(mark))
  |> json.parse(decoder)
  |> option.from_result
}

fn place_decoder() -> Decoder(Place) {
  decode.one_of(
    decode.at(["block"], input.tree_decoder()) |> decode.map(Block),
    [
      {
        use bytes <- decode.field("bytes", decode.int)
        use phase <- decode.field("phase", decode.string)
        decode.success(Text(bytes:, phase:))
      },
      decode.success(Call),
    ],
  )
}

/// The parts of the reply in their order, `None` if its text or calls are no
/// longer those that were kept.
fn parts(
  places: List(Place),
  text: BitArray,
  calls: List(input.ToolCall),
  done: List(Part),
) -> Option(List(Part)) {
  case places, calls {
    [], [] if text == <<>> -> Some(list.reverse(done))
    [Block(block), ..places], _ ->
      parts(places, text, calls, [Thought(block), ..done])
    [Call, ..places], [call, ..calls] ->
      parts(places, text, calls, [Called(call), ..done])
    [Text(bytes:, phase:), ..places], _ -> {
      let size = bit_array.byte_size(text)
      let cut = {
        use head <- result.try(bit_array.slice(text, 0, bytes))
        use rest <- result.try(bit_array.slice(text, bytes, size - bytes))
        use head <- result.map(bit_array.to_string(head))
        #(head, rest)
      }
      use #(head, rest) <- option.then(option.from_result(cut))
      parts(places, rest, calls, [Wrote(head, phase), ..done])
    }
    [], _ | [Call, ..], [] -> None
  }
}

/// A piece of a request, as the format of the provider shows it.
pub type Piece {
  Said(text: String)
  Returned(call_id: String, content: String, image: Option(String))
  Replied(Part)
}

/// A piece with the number of the message that it comes from.
pub type Placed {
  Placed(message: Int, piece: Piece, shown: Json)
}

type Sent {
  Sent(newest: List(Placed), before: Before)
}

/// The pieces of these messages, in order, and what then stands before the
/// reply. `start` is all that comes ahead of them in the request, and who is
/// asked. A piece without any text is left out, because providers refuse it.
pub fn pieces(
  messages: List(#(Int, input.Message)),
  start: String,
  show: fn(Piece) -> Json,
) -> #(List(Placed), Before) {
  let first = Sent([], Before(digest: domain.digest(start), last: ""))
  let sent =
    list.fold(messages, first, fn(sent, message) {
      let add = fn(sent, piece) { add(sent, message.0, piece, show) }
      case message.1 {
        input.Text(content:, ..) -> add(sent, Said(content))
        input.ToolResult(call_id:, content:, image:) ->
          add(sent, Returned(call_id:, content:, image:))
        input.Assistant(content:, reasoning:, calls:) -> {
          let found = {
            use kept <- option.then(read(reasoning))
            let sent = case kept.before.last == sent.before.last {
              True -> sent
              False -> add(sent, Said(kept.before.last))
            }
            use <- bool.guard(sent.before.digest != kept.before.digest, None)
            parts(kept.places, <<content:utf8>>, calls, [])
            |> option.map(fn(parts) { #(sent, parts) })
          }
          let #(sent, parts) =
            option.lazy_unwrap(found, fn() {
              #(sent, [Wrote(content, ""), ..list.map(calls, Called)])
            })
          // A provider refuses a reply that ends in the middle of thinking.
          let parts =
            list.reverse(parts)
            |> list.drop_while(fn(part) {
              case part {
                Thought(_) -> True
                Wrote(text:, ..) -> string.trim(text) == ""
                Called(_) -> False
              }
            })
            |> list.reverse
          list.fold(parts, sent, fn(sent, part) { add(sent, Replied(part)) })
        }
      }
    })
  #(list.reverse(sent.newest), sent.before)
}

fn add(
  sent: Sent,
  message: Int,
  piece: Piece,
  show: fn(Piece) -> Json,
) -> Sent {
  let #(empty, last) = case piece {
    Said(text:) -> #(string.trim(text) == "", text)
    Replied(Wrote(text:, ..)) -> #(string.trim(text) == "", "")
    Returned(..) | Replied(Thought(_)) | Replied(Called(_)) -> #(False, "")
  }
  use <- bool.guard(empty, sent)
  let shown = show(piece)
  let digest = domain.digest(sent.before.digest <> json.to_string(shown))
  Sent(
    [Placed(message:, piece:, shown:), ..sent.newest],
    Before(digest:, last:),
  )
}

/// The id of a call as every format takes it. Another model may have written
/// it, and an id is at most 64 letters, digits, `-` and `_` there.
pub fn call_id(id: String) -> String {
  let allowed =
    "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_"
  let characters = string.to_graphemes(id)
  case
    list.length(characters) <= 64
    && list.all(characters, string.contains(allowed, _))
  {
    True -> id
    False -> string.slice(domain.digest(id), 0, 40)
  }
}

/// The system messages at the beginning, which stand apart from the messages,
/// and the other ones with their numbers.
pub fn apart(
  messages: List(input.Message),
) -> #(List(String), List(#(Int, input.Message))) {
  let #(system, rest) =
    list.index_map(messages, fn(message, index) { #(index, message) })
    |> list.split_while(fn(message) {
      case message.1 {
        input.Text(role: "system", ..) -> True
        input.Text(..) | input.Assistant(..) | input.ToolResult(..) -> False
      }
    })
  let texts =
    list.filter_map(system, fn(message) {
      case message.1 {
        input.Text(content:, ..) if content != "" -> Ok(content)
        input.Text(..) | input.Assistant(..) | input.ToolResult(..) ->
          Error(Nil)
      }
    })
  #(texts, rest)
}
