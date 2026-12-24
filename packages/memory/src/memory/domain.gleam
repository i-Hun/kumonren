//// Rules of the module. Pure, without a database.

import gleam/bool
import gleam/list
import gleam/option.{type Option}
import gleam/result
import gleam/string
import gleam/time/timestamp.{type Timestamp}

/// Whose record it is. `Team` holds the name without `team/`.
pub type Owner {
  Personal(person: String)
  Team(name: String)
}

pub type Origin {
  Written(author: String)
  /// A copy that its author shared. `source_id` is the personal record.
  Shared(author: String, source_id: String)
}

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

pub type Step {
  Applied
  Repeated
}

pub type Refusal {
  Invalid(field: String)
  NotFound
  Denied
  IdReused
  IndexNotReady
}

/// Which records a person searches.
pub type Where {
  /// Their own and those of every team that they belong to.
  Everywhere
  InTeam(name: String)
}

/// What became of one pass over the index.
pub type Pass {
  Updated
  /// Somebody else works on the index.
  Busy
  /// The index belongs to another engine.
  NeedsRebuild
}

const text_limit = 4000

const query_limit = 1000

const most_results = 20

const id_limit = 128

const id_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_"

/// Not only whitespace, no null character, at most 4000 code points, which is
/// how PostgreSQL counts.
pub fn check_text(text: String) -> Result(Nil, Refusal) {
  check(text, text_limit, "text")
}

/// A question is text like a record, but shorter.
pub fn check_search(query: String, limit: Int) -> Result(Nil, Refusal) {
  use _ <- result.try(check(query, query_limit, "query"))
  case limit >= 1 && limit <= most_results {
    True -> Ok(Nil)
    False -> Error(Invalid("limit"))
  }
}

fn check(text: String, limit: Int, field: String) -> Result(Nil, Refusal) {
  use <- bool.guard(
    when: string.trim(text) == ""
      || string.contains(text, "\u{0000}")
      || list.length(string.to_utf_codepoints(text)) > limit,
    return: Error(Invalid(field)),
  )
  Ok(Nil)
}

/// The scope of a person or a team, as an engine and an index know it.
pub fn scope(owner: Owner) -> String {
  case owner {
    Personal(person:) -> "person/" <> person
    Team(name:) -> "team/" <> name
  }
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

/// A member who sees a team record may change it when they shared it, or when
/// they manage the team.
pub fn may_change(
  person: String,
  origin: Origin,
  manages manages: Bool,
) -> Result(Nil, Refusal) {
  case person == origin.author || manages {
    True -> Ok(Nil)
    False -> Error(Denied)
  }
}

/// The team of a path, `None` for the own records.
pub type Place =
  Option(String)
