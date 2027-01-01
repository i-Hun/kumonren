//// Slice: the skill under a label, for whoever puts it to use.

import gleam/bool
import gleam/dict.{type Dict}
import gleam/list
import gleam/result
import skill_hub/check
import skill_hub/domain
import skill_hub/read_skill/postgres
import skill_hub/store

/// In `skill`, `scopes` are those where the person may use skills.
pub type Command {
  Command(skill: domain.Key, label: String)
}

/// A text that passed the check, ready for a turn.
pub type Skill {
  Skill(
    card: domain.Card,
    version: Int,
    sha256: String,
    files: List(domain.File),
  )
}

/// The label alone is not enough: the registry takes any text as a skill, so
/// the digest must have a card of the check.
pub fn handle(
  database: store.Database,
  command: Command,
) -> Result(Skill, store.Refusal) {
  let Command(skill:, label:) = command
  use reached <- result.try(reach(database, skill))
  use stored <- result.try(
    postgres.read_label(database, reached, label)
    |> result.map_error(domain.Refused),
  )
  use cards <- result.try(
    postgres.find_cards(database.connection, [stored.sha256])
    |> result.map_error(domain.Refused),
  )
  checked(skill.name, stored, cards)
  |> result.replace_error(domain.NeverChecked)
}

/// A version that never passed the check under this name.
pub type Unchecked {
  Unchecked
}

/// `handle` for many skills, given as scope and name, with a fixed number of
/// queries. A skill of a scope outside of `own` is read only when it is shared
/// with one of `sharing`. A skill that `handle` would not find is not in the dictionary.
pub fn handle_many(
  database: store.Database,
  own own: List(String),
  sharing sharing: List(String),
  wanted wanted: List(#(String, String)),
  label label: String,
) -> Result(Dict(#(String, String), Result(Skill, Unchecked)), store.Refusal) {
  use reached <- result.try(reach_many(database, own, sharing, wanted))
  use stored <- result.try(
    postgres.read_labels(database, reached, label)
    |> result.map_error(domain.Refused),
  )
  use <- bool.guard(stored == [], Ok(dict.new()))
  use cards <- result.map(
    postgres.find_cards(
      database.connection,
      list.map(stored, fn(one) { { one.1 }.sha256 }),
    )
    |> result.map_error(domain.Refused),
  )
  list.map(stored, fn(one) {
    let #(skill, stored) = one
    #(skill, checked(skill.1, stored, cards))
  })
  |> dict.from_list
}

/// The version under the label, if the check passed this text under this name.
fn checked(
  name: String,
  stored: domain.Stored,
  cards: Dict(String, domain.Card),
) -> Result(Skill, Unchecked) {
  use card <- result.try(
    dict.get(cards, stored.sha256) |> result.replace_error(Unchecked),
  )
  use <- bool.guard(card.name != name, Error(Unchecked))
  Ok(Skill(
    card:,
    version: stored.version,
    sha256: stored.sha256,
    files: check.files(stored.text),
  ))
}

/// `reach` for many skills: the shares are asked once, and only when needed.
fn reach_many(
  database: store.Database,
  own: List(String),
  sharing: List(String),
  wanted: List(#(String, String)),
) -> Result(List(#(String, String)), store.Refusal) {
  let #(owned, foreign) =
    list.partition(wanted, fn(skill) { list.contains(own, skill.0) })
  use <- bool.guard(foreign == [], Ok(owned))
  use reach <- result.map(
    postgres.list_shared(database.connection, sharing)
    |> result.map_error(domain.Refused),
  )
  list.append(owned, list.filter(foreign, list.contains(reach.shared, _)))
}

/// A skill that is shared with the person is read as its owner reads it. One
/// that is not stays as it is, and the registry answers as for a skill that
/// does not exist.
fn reach(
  database: store.Database,
  skill: domain.Key,
) -> Result(domain.Key, store.Refusal) {
  use <- bool.guard(
    when: list.contains(skill.scopes, skill.scope),
    return: Ok(skill),
  )
  use reach <- result.map(
    postgres.list_shared(database.connection, skill.scopes)
    |> result.map_error(domain.Refused),
  )
  case list.contains(reach.shared, #(skill.scope, skill.name)) {
    True -> domain.Key(..skill, scopes: [skill.scope])
    False -> skill
  }
}
