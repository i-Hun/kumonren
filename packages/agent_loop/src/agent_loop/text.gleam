//// Ported from oh-my-pi (MIT, © Mario Zechner, Can Bölük,
//// Stencil Labs, Inc.):
//// packages/coding-agent/src/tools/streaming-output.ts, commit 268d05b.
//// packages/coding-agent/src/tools/match-line-format.ts, commit 268d05b.
////
//// Keeps a text within a number of bytes without breaking a character. Pure.

import gleam/bit_array
import gleam/int
import gleam/result
import gleam/string

/// Most bytes of one tool report, including notices.
pub const report_limit = 51_200

/// The start and the end of a text that is too long, and what is left out.
pub fn both_ends(text: String, limit: Int) -> String {
  let size = string.code_unit_size(text)
  case size <= limit {
    True -> text
    False -> {
      let half = int.max(0, limit - 60) / 2
      let first = start(text, half)
      let last = end(text, half)
      let left_out =
        size - string.code_unit_size(first) - string.code_unit_size(last)
      first
      <> "\n[... "
      <> int.to_string(left_out)
      <> " bytes left out ...]\n"
      <> last
    }
  }
}

/// The longest beginning within so many bytes that ends with a whole character.
pub fn start(text: String, bytes: Int) -> String {
  start_loop(<<text:utf8>>, int.min(bytes, string.code_unit_size(text)))
}

/// At most three steps: a character has up to four bytes.
fn start_loop(text: BitArray, bytes: Int) -> String {
  case whole(text, 0, bytes) {
    Ok(text) -> text
    Error(SplitCharacter) if bytes > 0 -> start_loop(text, bytes - 1)
    Error(SplitCharacter) -> ""
  }
}

fn end(text: String, bytes: Int) -> String {
  let size = string.code_unit_size(text)
  end_loop(<<text:utf8>>, size, int.min(bytes, size))
}

fn end_loop(text: BitArray, size: Int, bytes: Int) -> String {
  case whole(text, size - bytes, bytes) {
    Ok(text) -> text
    Error(SplitCharacter) if bytes > 0 -> end_loop(text, size, bytes - 1)
    Error(SplitCharacter) -> ""
  }
}

type SplitCharacter {
  SplitCharacter
}

fn whole(
  text: BitArray,
  at: Int,
  bytes: Int,
) -> Result(String, SplitCharacter) {
  bit_array.slice(text, at, bytes)
  |> result.try(bit_array.to_string)
  |> result.replace_error(SplitCharacter)
}

/// Whether every line fits.
pub type Fit {
  AllFit
  SomeLeftOut
}

/// The first lines that fit, and whether all of them did.
pub fn first_lines(lines: List(String), limit: Int) -> #(List(String), Fit) {
  case lines {
    [] -> #([], AllFit)
    [line, ..rest] -> {
      let left = limit - string.code_unit_size(line) - 1
      case left < 0 {
        True -> #([], SomeLeftOut)
        False -> {
          let #(kept, fit) = first_lines(rest, left)
          #([line, ..kept], fit)
        }
      }
    }
  }
}
