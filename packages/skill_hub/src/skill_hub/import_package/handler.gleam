//// Slice: keep what an outside package brought as drafts, with its origin.

import gleam/bool
import gleam/result
import pog.{type Connection} as _
import skill_hub/domain
import skill_hub/import_package/postgres
import skill_hub/outside
import skill_hub/store

/// Nothing is checked or published here: an import makes drafts, and they go
/// the usual way.
pub fn handle(
  database: Connection,
  command: outside.NewImport,
) -> Result(outside.Imported, store.Refusal) {
  use <- bool.guard(
    when: command.id == "",
    return: Error(domain.Invalid(field: "id")),
  )
  postgres.add(database, command) |> result.map_error(domain.Refused)
}
