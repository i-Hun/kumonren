//// Slice: start the next version of a skill or change its draft.

import gleam/option.{type Option}
import gleam/result
import skill_hub/bundle
import skill_hub/domain
import skill_hub/ports

pub type Command {
  Command(
    skill: domain.Key,
    version: Int,
    files: List(domain.File),
    seen: Option(String),
    person: String,
  )
}

/// A draft is not checked: people save unfinished work.
pub fn handle(
  store: ports.Store(refusal),
  command: Command,
) -> Result(domain.Outcome, domain.Refusal(refusal)) {
  let Command(skill:, version:, files:, seen:, person:) = command
  store.save_draft(
    skill,
    ports.Draft(version:, text: bundle.encode(files), seen:, person:),
  )
  |> result.map_error(domain.Refused)
}
