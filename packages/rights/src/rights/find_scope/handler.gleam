//// Slice: whether there is such a scope.

import gleam/result
import pog.{type Connection} as _
import rights/domain
import rights/find_scope/postgres
import rights/ports

/// Knows the company and the teams. A personal scope is in no table, so the
/// answer for it is `False`.
pub fn handle(
  database: Connection,
  scope: String,
) -> Result(Bool, ports.StoreError) {
  case domain.scope_from_text(scope) {
    Ok(scope) ->
      postgres.find(database, scope)
      |> result.map(fn(found) { found == domain.Exists })
    // A text that names no possible scope is like one that does not exist.
    Error(_) -> Ok(False)
  }
}
