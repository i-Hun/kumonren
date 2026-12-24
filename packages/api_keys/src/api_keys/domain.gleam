//// Rules of API keys. Pure: no database, clock, network or process.

import gleam/bool
import gleam/string

/// Whose key it is, and whose limits its requests count against.
pub type Owner {
  Person(id: String)
  Team(name: String)
}

/// What a key may do with what its owner may use.
pub type Access {
  /// Reading only.
  Read
  Write
}

pub type Key {
  Key(
    id: String,
    owner: Owner,
    name: String,
    access: Access,
    created_by: String,
    /// Seconds since 1970, like `expires_at`.
    created_at: Int,
    expires_at: Int,
    /// Neither revoked nor past its end date, by the clock of the database.
    live: Bool,
  )
}

pub type Refusal {
  Invalid(field: String)
  /// No such key, or one that no longer works.
  NotFound
  /// The owner used up the requests of this minute.
  TooMany(retry_after: Int)
}

/// Longest life of a key.
pub const max_days = 365

const name_limit = 100

/// The principal that acts for a key of a team begins with this.
const service_prefix = "service-"

pub fn check_new(name: String, days: Int) -> Result(Nil, Refusal) {
  let named =
    string.trim(name) != ""
    && string.length(name) <= name_limit
    && !string.contains(name, "\u{0000}")
  use <- bool.guard(!named, Error(Invalid("name")))
  use <- bool.guard(days < 1 || days > max_days, Error(Invalid("days")))
  Ok(Nil)
}

/// Who acts for a key of a team: a principal of its own, so it has no rights
/// of any person.
pub fn service_principal(id: String) -> String {
  service_prefix <> id
}

/// The key behind a principal; an `Error` for a person.
pub fn key_of_principal(person: String) -> Result(String, Nil) {
  case person {
    "service-" <> id -> Ok(id)
    _ -> Error(Nil)
  }
}

pub fn owner_to_text(owner: Owner) -> String {
  case owner {
    Person(id:) -> "person/" <> id
    Team(name:) -> "team/" <> name
  }
}

pub fn owner_from_text(text: String) -> Result(Owner, Nil) {
  case text {
    "person/" <> id -> Ok(Person(id))
    "team/" <> name -> Ok(Team(name))
    _ -> Error(Nil)
  }
}

pub fn access_to_text(access: Access) -> String {
  case access {
    Read -> "read"
    Write -> "write"
  }
}

pub fn access_from_text(text: String) -> Result(Access, Nil) {
  case text {
    "read" -> Ok(Read)
    "write" -> Ok(Write)
    _ -> Error(Nil)
  }
}
