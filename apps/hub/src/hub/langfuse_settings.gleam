//// Validates the one origin and the project keys used by Langfuse export.

import gleam/bit_array
import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri
import hub/company.{type Problem, Invalid}

pub const url_name = "KUMONREN_LANGFUSE_URL"

pub const public_key_name = "KUMONREN_LANGFUSE_PUBLIC_KEY"

pub const secret_key_name = "KUMONREN_LANGFUSE_SECRET_KEY"

pub const names = [url_name, public_key_name, secret_key_name]

pub opaque type Destination {
  Destination(base: String, public_key: String, secret_key: String)
}

type InvalidOrigin {
  InvalidOrigin
}

const max_key_bytes = 1024

/// Validates an explicit destination. Errors name only the rejected setting.
pub fn validate(
  url: String,
  public_key: String,
  secret_key: String,
) -> Result(Destination, Problem) {
  use base <- result.try(origin(url) |> result.replace_error(Invalid(url_name)))
  use <- bool.guard(
    !key(public_key) || string.contains(public_key, ":"),
    Error(Invalid(public_key_name)),
  )
  use <- bool.guard(!key(secret_key), Error(Invalid(secret_key_name)))
  Ok(Destination(base:, public_key:, secret_key:))
}

pub fn credentials(destination: Destination) -> #(String, String, String) {
  #(destination.base, destination.public_key, destination.secret_key)
}

fn origin(url: String) -> Result(String, InvalidOrigin) {
  // OTP treats an explicit empty port as absent. Refuse it rather than silently
  // changing the authority the operator supplied.
  use <- bool.guard(
    string.ends_with(url, ":")
      || string.ends_with(url, ":/")
      || !printable(bit_array.from_string(url), 33),
    Error(InvalidOrigin),
  )
  case uri.parse(url) {
    Ok(
      uri.Uri(
        scheme: Some(scheme),
        host: Some(host),
        port:,
        path:,
        userinfo: None,
        query: None,
        fragment: None,
      ) as base,
    )
      if { path == "" || path == "/" }
      && { scheme == "https" || { scheme == "http" && host == "127.0.0.1" } }
    -> {
      use <- bool.guard(!valid_port(port), Error(InvalidOrigin))
      use host <- result.try(origin_host(string.lowercase(host)))
      uri.origin(uri.Uri(..base, host: Some(host)))
      |> result.replace_error(InvalidOrigin)
    }
    _ -> Error(InvalidOrigin)
  }
}

fn valid_port(port: Option(Int)) -> Bool {
  case port {
    None -> True
    Some(port) -> port >= 1 && port <= 65_535
  }
}

fn origin_host(host: String) -> Result(String, InvalidOrigin) {
  // URI parsing validates a bracketed IPv6 address and returns it without the
  // brackets. The endpoint needs them back to separate the host from its port.
  use <- bool.guard(string.contains(host, ":"), Ok("[" <> host <> "]"))
  let labels = string.split(host, ".")
  use <- bool.guard(
    bit_array.byte_size(bit_array.from_string(host)) > 253
      || !list.all(labels, dns_label),
    Error(InvalidOrigin),
  )
  // The resolver can treat shorthand, zero-padded or hexadecimal numbers as
  // IPv4 addresses. Allow only their canonical four-octet decimal spelling.
  use <- bool.guard(!list.all(labels, address_number), Ok(host))
  case labels {
    [_, _, _, _] -> {
      use <- bool.guard(!list.all(labels, octet), Error(InvalidOrigin))
      Ok(host)
    }
    _ -> Error(InvalidOrigin)
  }
}

fn dns_label(label: String) -> Bool {
  let bytes = bit_array.from_string(label)
  label != ""
  && bit_array.byte_size(bytes) <= 63
  && !string.starts_with(label, "-")
  && !string.ends_with(label, "-")
  && dns_bytes(bytes)
}

fn dns_bytes(bytes: BitArray) -> Bool {
  case bytes {
    <<>> -> True
    <<byte, rest:bits>>
      if { byte >= 97 && byte <= 122 }
      || { byte >= 48 && byte <= 57 }
      || byte == 45
    -> dns_bytes(rest)
    _ -> False
  }
}

fn address_number(label: String) -> Bool {
  case label {
    "0x" <> hex if hex != "" -> digits(bit_array.from_string(hex), True)
    _ -> digits(bit_array.from_string(label), False)
  }
}

fn digits(bytes: BitArray, hex: Bool) -> Bool {
  case bytes {
    <<>> -> True
    <<byte, rest:bits>>
      if { byte >= 48 && byte <= 57 } || { hex && byte >= 97 && byte <= 102 }
    -> digits(rest, hex)
    _ -> False
  }
}

fn octet(label: String) -> Bool {
  case int.parse(label) {
    Ok(value) if value <= 255 -> int.to_string(value) == label
    _ -> False
  }
}

fn key(key: String) -> Bool {
  let bytes = bit_array.from_string(key)
  bit_array.byte_size(bytes) <= max_key_bytes
  && printable(bytes, 32)
  && string.trim(key) != ""
}

fn printable(bytes: BitArray, first: Int) -> Bool {
  case bytes {
    <<>> -> True
    <<byte, rest:bits>> if byte >= first && byte <= 126 -> printable(rest, first)
    _ -> False
  }
}
