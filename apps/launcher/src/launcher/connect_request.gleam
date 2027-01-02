//// What a caller of the gate asks for: a tunnel to a host and port, a page of an
//// `http://` address, or something that is refused.

import gleam/bit_array
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

/// The longest name of a host.
const host_limit = 253

pub const unreadable = "invalid-request"

/// `host` has the port unless that is 443.
pub type Wanted {
  /// `first` is what came after the headers.
  Tunnel(host: String, first: BitArray)
  /// The request as the host itself takes it, with all that came after it.
  Page(host: String, request: BitArray)
}

/// Anything else: the host it names, or `unreadable`.
pub type Refused {
  NotATunnel(told: String)
}

/// `None` until the headers are all there.
pub fn read(head: BitArray) -> Option(Result(Wanted, Refused)) {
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

fn target(head: BitArray, rest: BitArray) -> Result(Wanted, Refused) {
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
                Ok(443) -> Ok(Tunnel(string.lowercase(host), rest))
                Ok(_) -> Ok(Tunnel(string.lowercase(host) <> ":" <> port, rest))
                Error(NoPort) -> Error(NotATunnel(named(host)))
              }
          }
        _ -> Error(NotATunnel(unreadable))
      }
    [method, "http://" <> _ as address, "HTTP/1." <> _] -> {
      let host = host_of(address)
      let headers = string.split(text, "\r\n") |> list.drop(1)
      case host == unreadable || list.length(string.split(host, ":")) > 2 {
        True -> Error(NotATunnel(host))
        False -> Ok(Page(host, page(method, address, host, headers, rest)))
      }
    }
    [_, address, "HTTP/1." <> _] -> Error(NotATunnel(host_of(address)))
    _ -> Error(NotATunnel(unreadable))
  }
}

/// Headers that speak of the connection to the proxy, or that the gate writes.
const own_headers = [
  "host", "connection", "proxy-connection", "proxy-authorization", "keep-alive",
  "upgrade",
]

/// The host is asked to close the connection after its answer, so the next
/// request of the caller comes to the gate again. One that the caller sends
/// before that goes to this host, as in a tunnel, and never to another.
fn page(
  method: String,
  address: String,
  host: String,
  headers: List(String),
  rest: BitArray,
) -> BitArray {
  let after = string.drop_start(address, 7)
  let place = after |> before("/") |> before("?") |> before("#")
  let path = string.drop_start(after, string.length(place)) |> before("#")
  let path = case path {
    "/" <> _ -> path
    _ -> "/" <> path
  }
  let authority = case string.ends_with(host, ":80") {
    True -> string.drop_end(host, 3)
    False -> host
  }
  let kept =
    list.filter(headers, fn(header) {
      let name = before(header, ":") |> string.trim |> string.lowercase
      !list.contains(own_headers, name)
    })
  let head =
    [
      method <> " " <> path <> " HTTP/1.1",
      "Host: " <> authority,
      "Connection: close",
      ..kept
    ]
    |> string.join("\r\n")
  <<head:utf8, "\r\n\r\n":utf8, rest:bits>>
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
        [host, ""], "https" -> named(host)
        [host], _ | [host, ""], _ -> with_port(host, "80")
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
    Error(NoPort) -> unreadable
    Ok(443) -> host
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
