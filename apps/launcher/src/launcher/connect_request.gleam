//// What a caller of the gate asks for: a tunnel to port 443, or something that
//// is refused.

import gleam/bit_array
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

/// The longest name of a host.
const host_limit = 253

pub const unreadable = "invalid-request"

/// `None` until the headers are all there. `Error` is anything but a tunnel to
/// port 443: the host it names, or that it names none. The rest is what came
/// after them.
pub fn read(head: BitArray) -> Option(Result(#(String, BitArray), String)) {
  case split(head, <<>>) {
    None -> None
    Some(#(line, rest)) -> Some(target(line, rest))
  }
}

/// The headers and what follows them, once the empty line is there.
pub fn split(left: BitArray, seen: BitArray) -> Option(#(BitArray, BitArray)) {
  case left {
    <<"\r\n\r\n":utf8, rest:bytes>> -> Some(#(seen, rest))
    <<byte, rest:bytes>> -> split(rest, <<seen:bits, byte>>)
    _ -> None
  }
}

fn target(
  head: BitArray,
  rest: BitArray,
) -> Result(#(String, BitArray), String) {
  use text <- result.try(
    bit_array.to_string(head) |> result.replace_error(unreadable),
  )
  let line = before(text, "\r\n")
  case string.split(line, " ") {
    ["CONNECT", authority, "HTTP/1." <> _] ->
      case string.split(authority, ":") {
        [host, "443"] if host != "" ->
          case named(host) == unreadable {
            True -> Error(unreadable)
            False -> Ok(#(string.lowercase(host), rest))
          }
        [host, _] -> Error(named(host))
        _ -> Error(unreadable)
      }
    [_, address, "HTTP/1." <> _] ->
      case string.split_once(address, "://") {
        Ok(#(_, after)) -> {
          let authority = after |> before("/") |> before("?")
          // Never the name or the password in front of a host.
          let host = case string.split(authority, "@") {
            [_, host] -> host
            _ -> authority
          }
          Error(named(before(host, ":")))
        }
        Error(Nil) -> Error(unreadable)
      }
    _ -> Error(unreadable)
  }
}

fn before(text: String, mark: String) -> String {
  case string.split_once(text, mark) {
    Ok(#(first, _)) -> first
    Error(Nil) -> text
  }
}

/// A host of a refused request, short enough to be told.
fn named(host: String) -> String {
  case
    host != ""
    && bit_array.byte_size(bit_array.from_string(host)) <= host_limit
    // A name of a host is visible ASCII. Anything else could forge the log.
    && !list.any(string.to_utf_codepoints(host), is_unprintable)
  {
    True -> string.lowercase(host)
    False -> unreadable
  }
}

fn is_unprintable(point: UtfCodepoint) -> Bool {
  let number = string.utf_codepoint_to_int(point)
  number <= 32 || number >= 127
}
