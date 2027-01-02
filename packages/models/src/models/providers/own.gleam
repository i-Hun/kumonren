//// Whether the address of a model is a computer or a network of one's own. A
//// published provider is never at one, so only there may a model cost nothing.

import gleam/int
import gleam/list
import gleam/option.{Some}
import gleam/string
import gleam/uri

/// Names that the public internet does not resolve.
const private_names = [
  ".localhost", ".local", ".internal", ".lan", ".home.arpa", ".svc",
]

pub fn endpoint(url: String) -> Bool {
  case uri.parse(url) {
    Ok(uri.Uri(host: Some(host), ..)) -> own(string.lowercase(host))
    Ok(_) | Error(Nil) -> False
  }
}

fn own(host: String) -> Bool {
  let host = host |> without_end(".") |> without_start("[") |> without_end("]")
  case string.contains(host, ":") {
    True -> own_six(host)
    False ->
      case list.try_map(string.split(host, "."), int.parse) {
        Ok([first, second, _, _]) -> own_four(first, second)
        Ok(_) | Error(Nil) -> own_name(host)
      }
  }
}

/// Loopback, link-local and unique local addresses.
fn own_six(host: String) -> Bool {
  host == "::1" || list.any(["fc", "fd", "fe80:"], string.starts_with(host, _))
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

/// A name of one label, such as `ollama`, is resolved only close by.
fn own_name(host: String) -> Bool {
  host != ""
  && {
    !string.contains(host, ".")
    || list.any(private_names, string.ends_with(host, _))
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
