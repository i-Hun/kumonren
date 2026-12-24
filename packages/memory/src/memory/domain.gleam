//// Rules of the module. Pure, without a database.

import gleam/bool
import gleam/list
import gleam/option.{type Option}
import gleam/string
import gleam/time/timestamp.{type Timestamp}

/// Whose record it is. `Team` holds the name without `team/`.
pub type Owner {
  Personal(person: String)
  Team(name: String)
}

/// How the record came to be.
pub type Origin {
  Written(author: String)
  /// A copy that its author shared. `source_id` is the personal record.
  Shared(author: String, source_id: String)
}

/// One record with its whole text.
pub type Record {
  Record(
    record_id: String,
    owner: Owner,
    origin: Origin,
    text: String,
    created_at: Timestamp,
    updated_at: Timestamp,
  )
}

/// A change that was written now, or was already written.
pub type Step {
  Applied
  Repeated
}

/// Why a rule says no. The public file says when each one comes.
pub type Refusal {
  Invalid(field: String)
  NotFound
  Denied
  IdReused
}

const text_limit = 4000

const id_limit = 128

const id_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_"

/// Not only whitespace, no null character, at most 4000 code points, which is
/// how PostgreSQL counts.
pub fn check_text(text: String) -> Result(Nil, Refusal) {
  use <- bool.guard(
    when: string.trim(text) == ""
      || string.contains(text, "\u{0000}")
      || list.length(string.to_utf_codepoints(text)) > text_limit,
    return: Error(Invalid("text")),
  )
  Ok(Nil)
}

/// A new id: 1..128 characters from `A-Za-z0-9-_`.
pub fn check_id(id: String, field: String) -> Result(Nil, Refusal) {
  let given = string.to_graphemes(id)
  case
    id != ""
    && list.length(given) <= id_limit
    && list.all(given, string.contains(id_characters, _))
  {
    True -> Ok(Nil)
    False -> Error(Invalid(field))
  }
}

/// What the rights make of a member of the team.
pub type Standing {
  Manager
  PlainMember
}

/// A member who sees a team record may change it when they shared it, or when
/// they manage the team.
pub fn may_change(
  person: String,
  origin: Origin,
  standing: Standing,
) -> Result(Nil, Refusal) {
  case standing {
    Manager -> Ok(Nil)
    PlainMember if person == origin.author -> Ok(Nil)
    PlainMember -> Error(Denied)
  }
}

/// The team of a path, `None` for the own records.
pub type Place =
  Option(String)
