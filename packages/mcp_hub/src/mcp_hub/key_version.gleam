//// Which stored key of a person a call of a stateless server was prepared with.
//// The request carries a digest of the encrypted key under a random value of its
//// own: no server can read the key from it or follow it from call to call.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/dynamic/decode
import gleam/json
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import mcp_hub/vault.{type Sealed}

/// The field of `params._meta`.
const field = "kumonren.dev/key-version"

pub type Mismatch {
  /// The field is there and is no version.
  Unreadable
  /// Another key is kept now.
  Replaced
}

/// The field and its value for one request.
pub fn of(sealed: Sealed) -> #(String, String) {
  let nonce = crypto.strong_random_bytes(16)
  #(field, encode(nonce) <> "." <> encode(digest(nonce, sealed)))
}

/// A request without the field passes: whoever sent it prepared no key.
pub fn check(params: String, sealed: Sealed) -> Result(Nil, Mismatch) {
  let decoder =
    decode.optionally_at(
      ["_meta", field],
      None,
      decode.map(decode.string, Some),
    )
  use version <- result.try(
    json.parse(params, decoder) |> result.replace_error(Unreadable),
  )
  case version {
    None -> Ok(Nil)
    Some(version) -> {
      use #(nonce, sent) <- result.try(read(version))
      use <- bool.guard(
        !crypto.secure_compare(sent, digest(nonce, sealed)),
        Error(Replaced),
      )
      Ok(Nil)
    }
  }
}

fn read(version: String) -> Result(#(BitArray, BitArray), Mismatch) {
  let bytes = fn(text) {
    bit_array.base64_url_decode(text) |> result.replace_error(Unreadable)
  }
  use #(nonce, digest) <- result.try(
    string.split_once(version, ".") |> result.replace_error(Unreadable),
  )
  use nonce <- result.try(bytes(nonce))
  use digest <- result.try(bytes(digest))
  case bit_array.byte_size(nonce), bit_array.byte_size(digest) {
    16, 32 -> Ok(#(nonce, digest))
    _, _ -> Error(Unreadable)
  }
}

fn digest(nonce: BitArray, sealed: Sealed) -> BitArray {
  crypto.hmac(sealed.bytes, crypto.Sha256, nonce)
}

fn encode(bytes: BitArray) -> String {
  bit_array.base64_url_encode(bytes, False)
}
