//// What a caller of the gate asks for: a tunnel to a host and port, or
//// something that is refused.

import gleam/bit_array
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

/// The longest name of a host.
const host_limit = 253

pub const unreadable = "invalid-request"

/// Anything but a tunnel: the host it names, or `unreadable`.
pub type Refused {
  NotATunnel(told: String)
}

/// `None` until the headers are all there. With a tunnel comes its host, with
/// the port unless that is 443, and what came after the headers.
pub fn read(head: BitArray) -> Option(Result(#(String, BitArray), Refused)) {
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
) -> Result(#(String, BitArray), Refused) {
  use text <- result.try(
    bit_array.to_string(head) |> result.replace_error(NotATunnel(unreadable)),
  )
  let line = before(text, "\r\n")
  case string.split(line, " ") {
    ["CONNECT", authority, "HTTP/1." <> _] ->
      case string.split(authority, ":") {
        [host, port] if host != "" ->
          case named(host) == unreadable {
            True -> Error(NotATunnel(unreadable))
            False ->
              case port_of(port) {
                Ok(443) -> Ok(#(string.lowercase(host), rest))
                Ok(_) -> Ok(#(string.lowercase(host) <> ":" <> port, rest))
                Error(NoPort) -> Error(NotATunnel(named(host)))
              }
          }
        _ -> Error(NotATunnel(unreadable))
      }
    [_, address, "HTTP/1." <> _] -> Error(NotATunnel(host_of(address)))
    _ -> Error(NotATunnel(unreadable))
  }
}

/// The host in the address of a request, such as `http://example.com:8080/x`,
/// with the port unless that is 443, or `unreadable`.
pub fn host_of(address: String) -> String {
  case string.split_once(address, "://") {
    Error(Nil) -> unreadable
    Ok(#(scheme, after)) -> {
      let authority = after |> before("/") |> before("?") |> before("#")
      // Never the name or the password in front of a host.
      let place = string.split(authority, "@") |> list.last |> result.unwrap("")
      case string.split(place, ":"), string.lowercase(scheme) {
        [host], "https" -> named(host)
        [host], _ -> with_port(host, "80")
        [host, port], _ -> with_port(host, port)
        // An IPv6 address, as it was written.
        _, _ -> named(place)
      }
    }
  }
}

fn with_port(host: String, port: String) -> String {
  let host = named(host)
  case port_of(port) {
    Ok(443) | Error(NoPort) -> host
    Ok(_) if host == unreadable -> host
    Ok(_) -> host <> ":" <> port
  }
}

type NoPort {
  NoPort
}

/// A port written in the one way that the rules of hosts take.
fn port_of(text: String) -> Result(Int, NoPort) {
  case int.parse(text) {
    Ok(number) if number > 0 && number < 65_536 ->
      case int.to_string(number) == text {
        True -> Ok(number)
        False -> Error(NoPort)
      }
    Ok(_) | Error(Nil) -> Error(NoPort)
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
