//// Slice: the skill under a label, for whoever puts it to use.

import gleam/bool
import gleam/dict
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
  use card <- result.try(
    dict.get(cards, stored.sha256)
    |> result.replace_error(domain.NeverChecked),
  )
  use <- bool.guard(
    when: card.name != skill.name,
    return: Error(domain.NeverChecked),
  )
  Ok(Skill(
    card:,
    version: stored.version,
    sha256: stored.sha256,
    files: check.files(stored.text),
  ))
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
