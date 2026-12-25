//// Slice: keep what an outside package brought as drafts, with its origin.

import gleam/bool
import gleam/result
import skill_hub/domain
import skill_hub/outside
import skill_hub/ports

/// Nothing is checked or published here: an import makes drafts, and they go
/// the usual way.
pub fn handle(
  store: ports.Store(refusal),
  command: ports.NewImport,
) -> Result(outside.Imported, domain.Refusal(refusal)) {
  use <- bool.guard(
    when: command.id == "",
    return: Error(domain.Invalid(field: "id")),
  )
  store.import_package(command) |> result.map_error(domain.Refused)
}
