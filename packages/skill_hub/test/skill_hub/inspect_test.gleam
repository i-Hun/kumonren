//// An inspection returns the exact stored files, including unfixed findings.

import gleam/option.{None}
import registry
import skill_hub
import skill_hub/database

pub fn findings_come_with_the_files_test() -> Nil {
  use database <- database.with_db
  let store = skill_hub.postgres(database)
  let scope = database.fresh()
  let files = [skill_hub.File("run.sh", "a\u{202E}b")]
  let assert Ok(registry.Done) = database.save(store, scope, 1, files)
  let found = database.inspect(store, scope, 1)
  assert found.files == files
  assert found.findings
    == [
      skill_hub.Finding("SKILL.md", "no_instructions", ""),
      skill_hub.Finding("run.sh", "format_not_allowed", ""),
      skill_hub.Finding("run.sh", "hidden_character", "U+202E"),
    ]
}

pub fn a_foreign_text_is_one_finding_test() -> Nil {
  use database <- database.with_db
  let scope = database.fresh()
  let versions = registry.postgres(database)
  let record = database.record(scope)
  let assert Ok(registry.Done) =
    registry.save_draft(
      versions,
      scopes: [scope],
      record:,
      version: 1,
      body: "text",
      seen: None,
      person: "ann",
    )
  let assert Ok(#(version, _)) =
    registry.read_version(
      versions,
      scopes: [scope],
      record:,
      selector: registry.Numbered(1),
    )
  let found = database.inspect(skill_hub.postgres(database), scope, 1)
  assert found
    == skill_hub.Inspection(sha256: version.sha256, files: [], findings: [
      skill_hub.Finding("", "not_a_skill", ""),
    ])
}
