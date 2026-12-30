//// Keys with which programs ask an agent, for a person or for a team. Pure.

import gleam/bool
import gleam/list
import gleam/option.{type Option, Some}
import gleam/string

/// A key ends after at most a year, and nobody can make one without an end.
pub const longest_seconds = 31_622_400

/// Keys of one owner that work at the same time.
pub const owner_limit = 50

/// Whether there is room for this request, excluding the key it may repeat.
pub fn has_room(other_keys: Int) -> Bool {
  other_keys < owner_limit
}

/// Requests of one owner in a minute, with all their keys together.
pub const minute_limit = 120

const name_limit = 100

pub type Owner {
  Person(id: String)
  Team(name: String)
}

pub fn owner_to_text(owner: Owner) -> String {
  case owner {
    Person(id:) -> "person/" <> id
    Team(name:) -> "team/" <> name
  }
}

/// A text that names no owner.
pub type UnknownOwner {
  UnknownOwner(text: String)
}

/// The table holds no other text, so an `Error` is a defect.
pub fn owner_from_text(text: String) -> Result(Owner, UnknownOwner) {
  case text {
    "person/" <> id -> Ok(Person(id:))
    "team/" <> name -> Ok(Team(name:))
    _ -> Error(UnknownOwner(text))
  }
}

/// What a program may ask. `team` is the name of the team whose agent it is,
/// none for the person's own; `agent` is one that people wrote, as `scope/name`.
pub type Key {
  Key(
    id: String,
    owner: Owner,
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

/// `name` is for people, to tell the keys apart. A key of a team asks the agent
/// of this team and no other.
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
  let team = case key.owner {
    Person(_) -> key.team
    Team(name) -> Some(name)
  }
  Ok(NewKey(key: Key(..key, name:, team:), digest:, request_key:, seconds:))
}

const service = "service-"

/// Who acts for a program: the person whose key it is. A key of a team belongs
/// to nobody, so it is somebody of its own, whose id no person can have.
pub fn principal(key: Key) -> String {
  case key.owner {
    Person(id:) -> id
    Team(_) -> service <> key.id
  }
}

/// A principal or a name that belongs to no key.
pub type NotOfKey {
  NotOfKey(text: String)
}

/// The key behind a principal, an `Error` for a person.
pub fn key_of_principal(id: String) -> Result(String, NotOfKey) {
  case id {
    "service-" <> key_id -> Ok(key_id)
    _ -> Error(NotOfKey(id))
  }
}

/// The name that a conversation of a key has for people.
pub fn conversation(key_id: String, name: String) -> String {
  "key-" <> key_id <> "-" <> name
}

/// The key that this name of a conversation begins with.
pub fn key_of_conversation(name: String) -> Result(String, NotOfKey) {
  case string.split(name, "-") {
    ["key", key_id, _, ..] -> Ok(key_id)
    _ -> Error(NotOfKey(name))
  }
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

/// A key whose secret somebody has shown. `requests` counts those of its owner
/// in this minute, this one too.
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
      case shown.requests > minute_limit {
        True -> Error(TooFast)
        False -> Ok(shown.key)
      }
  }
}
