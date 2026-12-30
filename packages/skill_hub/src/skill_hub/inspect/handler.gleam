//// Slice: what the owner sees before a step: the files of one version in any
//// state and everything that the check finds in them.

import gleam/result
import skill_hub/check
import skill_hub/domain
import skill_hub/inspect/postgres
import skill_hub/store

/// A version in any state. Only the owner of the skill gets it.
pub type Command {
  Command(skill: domain.Key, version: Int)
}

/// Without findings the version may be submitted.
pub type Inspection {
  Inspection(
    sha256: String,
    files: List(domain.File),
    findings: List(domain.Finding),
  )
}

/// A text that this module did not write has no files here, only a finding.
pub fn handle(
  database: store.Database,
  offered: domain.Offered,
  command: Command,
) -> Result(Inspection, store.Refusal) {
  let Command(skill:, version:) = command
  use stored <- result.map(
    postgres.read(database, skill, version) |> result.map_error(domain.Refused),
  )
  Inspection(
    sha256: stored.sha256,
    files: check.files(stored.text),
    findings: case check.text(skill.name, stored.text, offered) {
      Ok(_) -> []
      Error(findings) -> findings
    },
  )
}
