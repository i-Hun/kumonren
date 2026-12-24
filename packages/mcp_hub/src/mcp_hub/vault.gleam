//// How the key of a server is kept: encrypted with a secret that only the hub
//// has, and bound to its server, its owner, its header and the address it is for.

import ffi
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

/// Opens the keys. It never appears in an error or a log.
pub opaque type Vault {
  /// Functions, so that nothing prints a key by accident. `previous` only opens,
  /// while the secret is being changed.
  Vault(key: fn() -> BitArray, previous: Option(fn() -> BitArray))
}

pub type Owner {
  Everybody
  Person(id: String)
}

/// What stands in the table.
pub type Sealed {
  Sealed(
    server: String,
    owner: Owner,
    header: String,
    url: String,
    bytes: BitArray,
  )
}

const secret_bytes = 32

/// Where the key of a person stands. OAuth asks for this header.
pub const personal_header = "authorization"

const value_limit = 8192

const header_characters = "abcdefghijklmnopqrstuvwxyz0123456789-_"

/// Headers that say how the request travels, not who sends it. The gateway
/// copies the last three into the body.
const taken_headers = [
  "host", "connection", "keep-alive", "proxy-connection", "transfer-encoding",
  "te", "upgrade", "trailer", "expect", "range", "via", "forwarded", "origin",
  "accept", "accept-encoding", "user-agent", "cookie", "last-event-id",
  "traceparent", "tracestate", "baggage",
]

pub fn vault(secret: String) -> Result(Vault, Nil) {
  use key <- result.map(key_of(secret))
  Vault(key, None)
}

/// Opens what the secret before this one has sealed, too.
pub fn accepting(vault: Vault, previous: String) -> Result(Vault, Nil) {
  use key <- result.map(key_of(previous))
  Vault(..vault, previous: Some(key))
}

fn key_of(secret: String) -> Result(fn() -> BitArray, Nil) {
  use <- bool.guard(
    bit_array.byte_size(<<secret:utf8>>) < secret_bytes,
    Error(Nil),
  )
  let key =
    crypto.hmac(<<"kumoren.mcp_hub.vault":utf8>>, crypto.Sha256, <<
      secret:utf8,
    >>)
  Ok(fn() { key })
}

pub fn seal(
  vault: Vault,
  server: String,
  owner: Owner,
  header: String,
  url: String,
  value: String,
) -> Result(Sealed, Nil) {
  ffi.aes_seal(<<value:utf8>>, vault.key(), about(server, owner, header, url))
  |> result.map(Sealed(server:, owner:, header:, url:, bytes: _))
}

/// Fails for another secret, and for a row that was changed by hand: the key of
/// one person does not open as that of another one.
pub fn open(vault: Vault, sealed: Sealed) -> Result(String, Nil) {
  case open_with(vault.key, sealed), vault.previous {
    Error(Nil), Some(previous) -> open_with(previous, sealed)
    opened, _ -> opened
  }
}

/// Whether the secret of now opens it, so that the previous one is not needed.
pub fn is_current(vault: Vault, sealed: Sealed) -> Bool {
  result.is_ok(open_with(vault.key, sealed))
}

fn open_with(key: fn() -> BitArray, sealed: Sealed) -> Result(String, Nil) {
  let Sealed(server:, owner:, header:, url:, bytes:) = sealed
  ffi.aes_open(bytes, key(), about(server, owner, header, url))
  |> result.try(bit_array.to_string)
}

/// Only the id of a person, the last part, could have a line break.
fn about(
  server: String,
  owner: Owner,
  header: String,
  url: String,
) -> BitArray {
  let place = server <> "\n" <> header <> "\n" <> url
  case owner {
    Everybody -> <<place:utf8>>
    Person(id:) -> <<place:utf8, "\n":utf8, id:utf8>>
  }
}

pub fn valid_header(header: String) -> Bool {
  header != ""
  && string.length(header) <= 64
  && list.all(string.to_graphemes(header), string.contains(header_characters, _))
  && !list.contains(taken_headers, header)
  && !string.starts_with(header, "mcp-")
  && !string.starts_with(header, "x-kumoren-")
  && !string.starts_with(header, "content-")
}

/// Visible ASCII, and spaces inside: a line break would add a header.
pub fn valid_value(value: String) -> Bool {
  let bytes = <<value:utf8>>
  let size = bit_array.byte_size(bytes)
  size > 0
  && size <= value_limit
  && string.trim(value) == value
  && is_visible(bytes)
}

fn is_visible(bytes: BitArray) -> Bool {
  case bytes {
    <<>> -> True
    <<byte, rest:bits>> if byte >= 32 && byte < 127 -> is_visible(rest)
    _ -> False
  }
}
