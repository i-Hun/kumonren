//// Rules of the module. Pure, without a database.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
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
  /// The agent of the author wrote it for them in this turn.
  ByAgent(author: String, turn_id: String)
}

/// Where a personal record without a source is from.
pub fn written(author: String, turn: Option(String)) -> Origin {
  case turn {
    Some(turn_id) -> ByAgent(author:, turn_id:)
    None -> Written(author:)
  }
}

/// One record with its whole text.
pub type Record {
  Record(
    record_id: String,
    owner: Owner,
    origin: Origin,
    agent: Option(String),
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
  IndexNotReady
  /// The person deleted the record that their agent wrote under this id.
  Deleted
}

/// Which records a person searches.
pub type Where {
  /// Their own and those of every team that they belong to.
  Everywhere
  PersonalOnly
  InTeam(name: String)
  InAgent(name: String)
}

/// What became of one pass over the index.
pub type Pass {
  /// The engine will never take these records as they are.
  Updated(refused: List(String))
  /// Somebody else works on the index.
  Busy
  /// The index belongs to another engine.
  NeedsRebuild
}

/// How far the build of an index is.
pub type Stage {
  /// The engine has to forget all that it has.
  Empty
  /// The records that the engine lacks are marked as changed.
  Filling
  Ready
}

/// A complete index: how many records there are, and which of them the engine
/// refused in this pass.
pub type Built {
  Built(records: Int, refused: List(String))
}

const text_limit = 4000

const query_limit = 1000

const most_results = 20

const id_limit = 128

const id_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_"

/// Not blank, no null character, at most 4000 code points, which is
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
    when: is_blank(text)
      || string.contains(text, "\u{0000}")
      || list.length(string.to_utf_codepoints(text)) > limit,
    return: Error(Invalid(field)),
  )
  Ok(Nil)
}

/// Only white space, by the list that Hindsight has from Python: it refuses such
/// a text. `string.trim` knows other characters.
fn is_blank(text: String) -> Bool {
  use codepoint <- list.all(string.to_utf_codepoints(text))
  case string.utf_codepoint_to_int(codepoint) {
    0x0085 | 0x00A0 | 0x1680 | 0x2028 | 0x2029 | 0x202F | 0x205F | 0x3000 ->
      True
    code ->
      { code >= 0x0009 && code <= 0x000D }
      || { code >= 0x001C && code <= 0x0020 }
      || { code >= 0x2000 && code <= 0x200A }
  }
}

/// The scope of a person or a team, as an engine and an index know it.
pub fn scope(owner: Owner) -> String {
  case owner {
    Personal(person:) -> "person/" <> person
    Team(name:) -> "team/" <> name
  }
}

/// A catalog name, not a path, version, or arbitrary scope.
pub fn check_agent(name: String) -> Result(Nil, Refusal) {
  let words = string.split(name, "-")
  let characters = "abcdefghijklmnopqrstuvwxyz0123456789"
  case
    string.length(name) <= 64
    && list.all(words, fn(word) {
      word != ""
      && list.all(string.to_graphemes(word), string.contains(characters, _))
    })
  {
    True -> Ok(Nil)
    False -> Error(Invalid("agent"))
  }
}

/// Exactly one person, never a team or an empty tag.
pub fn is_person_scope(scope: String) -> Bool {
  case scope {
    "person/" <> person -> person != "" && !string.contains(person, "/")
    _ -> False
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
