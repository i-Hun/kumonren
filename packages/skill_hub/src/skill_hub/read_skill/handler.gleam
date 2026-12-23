//// Slice: the skill under a label, for whoever puts it to use.

import gleam/bool
import gleam/option
import gleam/result
import skill_hub/check
import skill_hub/domain
import skill_hub/ports

pub type Command {
  Command(skill: domain.Key, label: String)
}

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
  store: ports.Store(refusal),
  command: Command,
) -> Result(Skill, domain.Refusal(refusal)) {
  let Command(skill:, label:) = command
  use stored <- result.try(
    store.read_label(skill, label) |> result.map_error(domain.Refused),
  )
  use found <- result.try(
    store.find_card(stored.sha256) |> result.map_error(domain.Refused),
  )
  use card <- result.try(found |> option.to_result(domain.NeverChecked))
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
