//// Slice: what the owner sees before a step: the files of one version in any
//// state and everything that the check finds in them.

import gleam/result
import skill_hub/check
import skill_hub/domain
import skill_hub/ports

pub type Command {
  Command(skill: domain.Key, version: Int)
}

pub type Inspection {
  Inspection(
    sha256: String,
    files: List(domain.File),
    findings: List(domain.Finding),
  )
}

pub fn handle(
  store: ports.Store(refusal),
  command: Command,
) -> Result(Inspection, domain.Refusal(refusal)) {
  let Command(skill:, version:) = command
  use stored <- result.map(
    store.read_version(skill, version) |> result.map_error(domain.Refused),
  )
  Inspection(
    sha256: stored.sha256,
    files: check.files(stored.text),
    findings: case check.text(skill.name, stored.text, store.offered) {
      Ok(_) -> []
      Error(findings) -> findings
    },
  )
}
