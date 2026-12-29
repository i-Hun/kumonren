//// Slice: link a Mattermost account to a person with a one-time code.

import gleam/bit_array
import gleam/crypto
import gleam/option.{type Option}
import gleam/result
import gleam/string
import mattermost/ports.{type Failure, type Store}

/// Random bytes of a code: 128 bits.
const code_bytes = 16

/// A new code of this person. It replaces their open one.
pub fn issue(
  store: Store,
  person_id: String,
  ttl_seconds: Int,
) -> Result(String, Failure) {
  let code =
    crypto.strong_random_bytes(code_bytes)
    |> bit_array.base16_encode
    |> string.lowercase
  store.add_code(person_id, digest(code), ttl_seconds)
  |> result.replace(code)
}

/// The person that the account is linked to now, or none for a bad code.
pub fn link(
  store: Store,
  code: String,
  user_id: String,
) -> Result(Option(String), Failure) {
  store.link(digest(string.lowercase(string.trim(code))), user_id)
}

fn digest(code: String) -> String {
  crypto.hash(crypto.Sha256, <<code:utf8>>)
  |> bit_array.base16_encode
  |> string.lowercase
}
