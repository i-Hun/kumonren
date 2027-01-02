//// Server-sent events from bytes that are cut anywhere. Pure.

import gleam/bit_array
import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string

/// The bytes after the last line end.
pub opaque type Lines {
  Lines(byte_limit: Int, pieces: List(BitArray), bytes: Int)
}

/// A line may be longer than `byte_limit` and never end.
pub type TooLong {
  TooLong
}

pub fn is_event_stream(headers: List(#(String, String))) -> Bool {
  case list.key_find(headers, "content-type") {
    Ok(value) ->
      string.starts_with(string.lowercase(value), "text/event-stream")
    Error(Nil) -> False
  }
}

pub fn new(byte_limit: Int) -> Lines {
  Lines(byte_limit:, pieces: [], bytes: 0)
}

/// The data of every line that has ended, in order. Everything else is skipped:
/// comments, empty lines and the names of events, which the data repeats.
pub fn push(
  lines: Lines,
  bytes: BitArray,
) -> Result(#(Lines, List(BitArray)), TooLong) {
  push_on(lines, bytes, [])
}

fn push_on(
  lines: Lines,
  bytes: BitArray,
  found: List(BitArray),
) -> Result(#(Lines, List(BitArray)), TooLong) {
  let #(head, rest) = case split_line(bytes) {
    Some(#(head, rest)) -> #(head, Some(rest))
    None -> #(bytes, None)
  }
  let size = lines.bytes + bit_array.byte_size(head)
  use <- bool.guard(size > lines.byte_limit, Error(TooLong))
  let pieces = [head, ..lines.pieces]
  case rest {
    None -> Ok(#(Lines(..lines, pieces:, bytes: size), list.reverse(found)))
    Some(rest) -> {
      let found = case pieces |> list.reverse |> bit_array.concat {
        <<"data:":utf8, data:bytes>> -> [data, ..found]
        _ -> found
      }
      push_on(new(lines.byte_limit), rest, found)
    }
  }
}

/// The bytes before the first line end and those after it, if one came.
pub fn split_line(bytes: BitArray) -> Option(#(BitArray, BitArray)) {
  use at <- option.then(line_end(bytes, 0))
  case bytes {
    <<head:bytes-size(at), "\n":utf8, rest:bytes>> -> Some(#(head, rest))
    _ -> None
  }
}

fn line_end(bytes: BitArray, at: Int) -> Option(Int) {
  case bytes {
    <<"\n":utf8, _:bytes>> -> Some(at)
    <<_, rest:bytes>> -> line_end(rest, at + 1)
    _ -> None
  }
}
