//// What an administrator sets about the directory in the web UI, and the keys
//// with which the directory comes. A key is shown once and kept as a digest.

import directory/settings/postgres
import gleam/bit_array
import gleam/crypto
import gleam/result
import gleam/string
import pog
import storage

pub type Settings =
  postgres.Settings

/// Claim, groups with roles, allowed groups and revision, 0 for new settings.
pub const settings = postgres.Settings

pub type Key =
  postgres.Key

pub const read = postgres.read

/// The new revision, or `None` when somebody else was first.
pub const save = postgres.save

/// Whether the settings of this revision were still there.
pub const drop = postgres.drop

pub const keys = postgres.keys

pub const remove_key = postgres.remove_key

/// How many keys there were. For a restored database.
pub const remove_every_key = postgres.remove_every_key

/// Its id and the key itself, which nothing shows again.
pub fn new_key(
  database: pog.Connection,
) -> Result(#(String, String), storage.Failure) {
  let id = random(16) |> bit_array.base16_encode |> string.lowercase
  let key = "directory_" <> bit_array.base64_url_encode(random(32), False)
  postgres.add_key(database, id, digest(key)) |> result.replace(#(id, key))
}

/// What is compared instead of a key.
pub fn digest(key: String) -> String {
  crypto.hash(crypto.Sha256, <<key:utf8>>)
  |> bit_array.base16_encode
  |> string.lowercase
}

fn random(bytes: Int) -> BitArray {
  crypto.strong_random_bytes(bytes)
}
