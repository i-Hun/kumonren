//// Slice: start the next version of a skill or change its draft.

import gleam/bool
import gleam/option.{type Option}
import gleam/result
import skill_hub/bundle
import skill_hub/domain
import skill_hub/front_matter
import skill_hub/save_draft/postgres
import skill_hub/store

/// `seen` is the digest of the draft that the person changed, `None` for a new
/// version.
pub type Command {
  Command(
    skill: domain.Key,
    version: Int,
    files: List(domain.File),
    seen: Option(String),
    person: String,
  )
}

/// A draft is not checked: people save unfinished work. Only the name of a new
/// skill is, because it stays for good and a wrong one could never pass.
pub fn handle(
  database: store.Database,
  command: Command,
) -> Result(domain.Outcome, store.Refusal) {
  let Command(skill:, version:, files:, seen:, person:) = command
  use <- bool.guard(
    when: version == 1 && !front_matter.is_name(skill.name),
    return: Error(domain.Invalid(field: "name")),
  )
  postgres.save(database, skill, version, bundle.encode(files), seen, person)
  |> result.map_error(domain.Refused)
}
