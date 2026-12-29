//// Which ids, codes, names and leases are valid. Pure.

import gleam/list
import gleam/string

const id_limit = 64

const code_limit = 64

const lease_limit = 3600

/// The limit and the characters of a sandbox name of the launcher.
const sandbox_name_limit = 40

const sandbox_name_characters = "abcdefghijklmnopqrstuvwxyz0123456789-"

const id_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_"

const code_characters = "abcdefghijklmnopqrstuvwxyz0123456789_"

/// 1 to 64 letters, digits, `-` and `_`.
pub fn is_id(value: String) -> Bool {
  made_of(value, id_characters, id_limit)
}

/// 1 to 64 lower-case letters, digits and `_`.
pub fn is_code(value: String) -> Bool {
  made_of(value, code_characters, code_limit)
}

/// 1 to 40 lower-case letters, digits and `-`, without `-` at the ends.
pub fn is_sandbox_name(value: String) -> Bool {
  made_of(value, sandbox_name_characters, sandbox_name_limit)
  && !string.starts_with(value, "-")
  && !string.ends_with(value, "-")
}

/// From one second to one hour.
pub fn is_lease(seconds: Int) -> Bool {
  seconds >= 1 && seconds <= lease_limit
}

fn made_of(value: String, allowed: String, limit: Int) -> Bool {
  let characters = string.to_graphemes(value)
  let length = list.length(characters)
  length > 0
  && length <= limit
  && list.all(characters, string.contains(allowed, _))
}
