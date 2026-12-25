//// The secret of a key. The hub shows it once and keeps only the digest.

import gleam/bit_array
import gleam/crypto
import gleam/string

/// People and scanners of leaked secrets see what it is.
const prefix = "kumonren_"

pub fn new() -> String {
  prefix <> bit_array.base64_url_encode(crypto.strong_random_bytes(32), False)
}

/// Whether a token claims to be the secret of a key.
pub fn is_secret(token: String) -> Bool {
  string.starts_with(token, prefix)
}

pub fn digest(secret: String) -> String {
  crypto.hash(crypto.Sha256, <<secret:utf8>>)
  |> bit_array.base16_encode
  |> string.lowercase
}

pub fn new_id() -> String {
  crypto.strong_random_bytes(8)
  |> bit_array.base16_encode
  |> string.lowercase
}
