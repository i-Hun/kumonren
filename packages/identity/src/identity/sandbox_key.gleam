//// The key of one sandbox. The launcher derives it again from its own secret,
//// so nobody has to store it.

import gleam/bit_array
import gleam/crypto
import gleam/string

/// The version keeps this use of the secret apart from any other.
const context = "kumonren.sandbox.v1/"

/// The same secret and name always give the same key, 64 characters of hex.
pub fn handle(secret: String, name: String) -> String {
  crypto.hmac(<<context:utf8, name:utf8>>, crypto.Sha256, <<secret:utf8>>)
  |> bit_array.base16_encode
  |> string.lowercase
}
