//// Rules of addresses and sign-ins; pure.

import gleam/bit_array
import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

pub type Invalid {
  BadAddress
  BadUsername
  BadPassword
}

pub const logins_per_person = 100

const address_bytes = 8000

const host_characters = "abcdefghijklmnopqrstuvwxyz0123456789.-"

/// The origin as `location.origin` of a page reports it. Only `https`, and
/// `http` on this computer, so that no password crosses a network in the clear.
pub fn origin(url: String) -> Result(String, Invalid) {
  use #(scheme, host, port) <- result.try(parts(url))
  let local = host == "127.0.0.1" || host == "localhost"
  use <- bool.guard(scheme == "http" && !local, Error(BadAddress))
  let usual = case scheme {
    "http" -> 80
    _ -> 443
  }
  let suffix = case port {
    Some(port) if port != usual -> ":" <> int.to_string(port)
    Some(_) | None -> ""
  }
  Ok(scheme <> "://" <> host <> suffix)
}

/// A web address that the browser may be sent to.
pub fn openable(url: String) -> Result(Nil, Invalid) {
  parts(url) |> result.replace(Nil)
}

/// Scheme, host in lower case and the port, if one is written. A host holds only
/// `host_characters`, so nothing that a browser reads otherwise than we do.
fn parts(url: String) -> Result(#(String, String, Option(Int)), Invalid) {
  let bytes = bit_array.byte_size(<<url:utf8>>)
  use <- bool.guard(bytes > address_bytes, Error(BadAddress))
  use #(scheme, rest) <- result.try(
    string.split_once(url, "://") |> result.replace_error(BadAddress),
  )
  let scheme = string.lowercase(scheme)
  use <- bool.guard(scheme != "http" && scheme != "https", Error(BadAddress))
  let authority =
    list.fold(["/", "?", "#"], rest, fn(rest, end) {
      case string.split_once(rest, end) {
        Ok(#(before, _)) -> before
        Error(Nil) -> rest
      }
    })
  use #(host, port) <- result.try(case string.split(authority, ":") {
    [host] -> Ok(#(host, None))
    [host, ""] -> Ok(#(host, None))
    [host, written] ->
      case int.parse(written) {
        Ok(port) if port > 0 && port < 65_536 -> Ok(#(host, Some(port)))
        Ok(_) | Error(Nil) -> Error(BadAddress)
      }
    _ -> Error(BadAddress)
  })
  let host = string.lowercase(host)
  let ascii =
    host != ""
    && list.all(string.to_graphemes(host), string.contains(host_characters, _))
  case ascii {
    True -> Ok(#(scheme, host, port))
    False -> Error(BadAddress)
  }
}

pub fn username(value: String) -> Result(Nil, Invalid) {
  within(value, 200, BadUsername)
}

pub fn password(value: String) -> Result(Nil, Invalid) {
  within(value, 1000, BadPassword)
}

fn within(value: String, most: Int, error: Invalid) -> Result(Nil, Invalid) {
  let length = string.length(value)
  case length >= 1 && length <= most {
    True -> Ok(Nil)
    False -> Error(error)
  }
}
