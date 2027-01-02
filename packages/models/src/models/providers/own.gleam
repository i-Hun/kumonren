//// Whether the address of a model is a computer or a network of one's own. A
//// published provider is never at one, so only there may a model cost nothing.

import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleam/uri

/// Names that the public internet does not resolve.
const private_names = [
  ".localhost", ".local", ".internal", ".lan", ".home.arpa", ".svc",
]

/// An address with userinfo is not own: it reads like one host and may be another.
pub fn endpoint(url: String) -> Bool {
  case uri.parse(url) {
    Ok(uri.Uri(userinfo: None, host: Some(host), ..)) -> own(host)
    Ok(_) | Error(Nil) -> False
  }
}

fn own(host: String) -> Bool {
  let bare = host |> without_start("[") |> without_end("]")
  case string.contains(bare, ":") {
    True -> own_six(string.lowercase(bare))
    False -> plain(host) && own_host(string.lowercase(host))
  }
}

/// No percent escape and no other dot than `.`, which a client may decode into a
/// public name. Checked before lowercasing, which turns some other letters into
/// these.
fn plain(host: String) -> Bool {
  host
  |> string.to_graphemes
  |> list.all(string.contains(
    "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.",
    _,
  ))
}

/// A last label that starts with a digit makes the host a spelling of an IPv4
/// address.
fn own_host(host: String) -> Bool {
  let bare = without_end(host, ".")
  let labels = string.split(bare, ".")
  case list.last(labels) {
    Ok(last) ->
      case starts_with_digit(last) {
        True -> own_octets(labels)
        // One label with a dot after it is a whole public name, such as `ai.`.
        False -> own_name(bare) && { bare == host || list.length(labels) > 1 }
      }
    Error(Nil) -> False
  }
}

fn starts_with_digit(label: String) -> Bool {
  case string.first(label) {
    Ok(first) -> string.contains("0123456789", first)
    Error(Nil) -> False
  }
}

type NotOctet {
  NotOctet
}

/// Only four decimal numbers without leading zeros are read alike everywhere.
fn own_octets(labels: List(String)) -> Bool {
  case list.try_map(labels, octet) {
    Ok([first, second, _, _]) -> own_four(first, second)
    Ok(_) | Error(NotOctet) -> False
  }
}

fn octet(label: String) -> Result(Int, NotOctet) {
  case int.parse(label) {
    Ok(number) if number >= 0 && number <= 255 ->
      case int.to_string(number) == label {
        True -> Ok(number)
        False -> Error(NotOctet)
      }
    Ok(_) | Error(Nil) -> Error(NotOctet)
  }
}

/// Loopback, link-local and unique local addresses.
fn own_six(host: String) -> Bool {
  host == "::1"
  || string.starts_with(host, "fe80:")
  || case string.split_once(host, ":") {
    // A shorter first group has zeros in front: `fc::1` is `00fc::1`.
    Ok(#(group, _)) ->
      string.length(group) == 4
      && list.any(["fc", "fd"], string.starts_with(group, _))
    Error(Nil) -> False
  }
}

/// Loopback, link-local, private and shared addresses.
fn own_four(first: Int, second: Int) -> Bool {
  case first, second {
    10, _ | 127, _ | 192, 168 | 169, 254 -> True
    172, _ -> second >= 16 && second <= 31
    100, _ -> second >= 64 && second <= 127
    _, _ -> False
  }
}

fn own_name(host: String) -> Bool {
  case string.contains(host, ".") {
    True -> list.any(private_names, string.ends_with(host, _))
    False -> host != "" && !top_level(host)
  }
}

/// A name of one label, such as `ollama`, is resolved only close by, unless it
/// may be a top-level domain: a country code of two letters or an `xn--` name.
/// ICANN forbids generic top-level domains without a dot.
fn top_level(label: String) -> Bool {
  string.starts_with(label, "xn--")
  || {
    string.length(label) == 2
    && list.all(string.to_graphemes(label), string.contains(
      "abcdefghijklmnopqrstuvwxyz",
      _,
    ))
  }
}

fn without_start(text: String, start: String) -> String {
  case string.starts_with(text, start) {
    True -> string.drop_start(text, string.length(start))
    False -> text
  }
}

fn without_end(text: String, end: String) -> String {
  case string.ends_with(text, end) {
    True -> string.drop_end(text, string.length(end))
    False -> text
  }
}
