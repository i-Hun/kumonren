//// Keys with which programs ask an agent of a person. Pure.

import gleam/bool
import gleam/list
import gleam/option.{type Option}
import gleam/string

/// A key ends after at most a year, and nobody can make one without an end.
pub const longest_seconds = 31_622_400

/// Keys of one person that work at the same time.
pub const person_limit = 50

/// Requests of one key in a minute.
pub const minute_limit = 120

const name_limit = 100

/// What a program may ask. `team` is the name of the team whose agent it is,
/// none for the person's own; `agent` is one that people wrote, as `scope/name`.
pub type Key {
  Key(
    id: String,
    person_id: String,
    name: String,
    team: Option(String),
    agent: Option(String),
  )
}

pub type NewKey {
  NewKey(key: Key, digest: String, request_key: String, seconds: Int)
}

pub type Invalid {
  InvalidName
  InvalidPeriod
}

/// `name` is for the person, to tell their keys apart.
pub fn new_key(
  key: Key,
  digest digest: String,
  request_key request_key: String,
  seconds seconds: Int,
) -> Result(NewKey, Invalid) {
  let name = string.trim(key.name)
  let long = string.length(name) > name_limit
  use <- bool.guard(name == "" || long || is_hiding(name), Error(InvalidName))
  use <- bool.guard(
    seconds < 1 || seconds > longest_seconds,
    Error(InvalidPeriod),
  )
  Ok(NewKey(key: Key(..key, name:), digest:, request_key:, seconds:))
}

/// PostgreSQL cannot store the null character, and a name is one line.
fn is_hiding(name: String) -> Bool {
  string.to_utf_codepoints(name)
  |> list.any(fn(point) {
    let code = string.utf_codepoint_to_int(point)
    code < 0x20 || code == 0x7F
  })
}

pub type State {
  Works
  Expired
  Revoked
}

pub fn state(revoked revoked: Bool, expired expired: Bool) -> State {
  case revoked, expired {
    True, _ -> Revoked
    False, True -> Expired
    False, False -> Works
  }
}

/// A key whose secret somebody has shown. `requests` counts those of this
/// minute, this one too.
pub type Shown {
  Shown(key: Key, state: State, requests: Int)
}

pub type Turned {
  KeyExpired
  KeyRevoked
  TooFast
}

pub fn judge(shown: Shown) -> Result(Key, Turned) {
  case shown.state {
    Revoked -> Error(KeyRevoked)
    Expired -> Error(KeyExpired)
    Works ->
      case shown.requests > minute_limit * 1000 {
        True -> Error(TooFast)
        False -> Ok(shown.key)
      }
  }
}
