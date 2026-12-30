//// Slice: link a Mattermost account to a person with a one-time code.

import gleam/bit_array
import gleam/crypto
import gleam/option.{type Option}
import gleam/result
import gleam/string
import mattermost/accounts/postgres
import mattermost/ports.{type Failure}
import pog.{type Connection} as _

/// Random bytes of a code: 128 bits.
const code_bytes = 16

pub const code_seconds = 600

/// A new code of this person. It replaces their open one.
pub fn issue(
  database: Connection,
  person_id: String,
) -> Result(String, Failure) {
  issue_for(database, person_id, code_seconds)
}

/// Of a link code the tables hold only the digest.
pub fn issue_for(
  database: Connection,
  person_id: String,
  ttl_seconds: Int,
) -> Result(String, Failure) {
  let code =
    crypto.strong_random_bytes(code_bytes)
    |> bit_array.base16_encode
    |> string.lowercase
  postgres.add_code(database, person_id, digest(code), ttl_seconds)
  |> result.replace(code)
}

/// The person that the account is linked to now, or none for a bad code.
pub fn link(
  database: Connection,
  code: String,
  user_id: String,
) -> Result(Option(String), Failure) {
  postgres.link(database, digest(string.lowercase(string.trim(code))), user_id)
}

fn digest(code: String) -> String {
  crypto.hash(crypto.Sha256, <<code:utf8>>)
  |> bit_array.base16_encode
  |> string.lowercase
}
