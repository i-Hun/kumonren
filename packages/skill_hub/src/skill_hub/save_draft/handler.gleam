//// Slice: start the next version of a skill or change its draft.

import gleam/bool
import gleam/option.{type Option}
import gleam/result
import skill_hub/bundle
import skill_hub/domain
import skill_hub/front_matter
import skill_hub/ports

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
  store: ports.Store(refusal),
  command: Command,
) -> Result(domain.Outcome, domain.Refusal(refusal)) {
  let Command(skill:, version:, files:, seen:, person:) = command
  use <- bool.guard(
    when: version == 1 && !front_matter.is_name(skill.name),
    return: Error(domain.Invalid(field: "name")),
  )
  store.save_draft(
    skill,
    ports.Draft(version:, text: bundle.encode(files), seen:, person:),
  )
  |> result.map_error(domain.Refused)
}
