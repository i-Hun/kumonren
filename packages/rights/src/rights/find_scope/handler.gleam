//// Slice: whether there is such a scope.

import rights/domain
import rights/ports

/// Knows the company and the teams. A personal scope is in no table, so the
/// answer for it is `False`.
pub fn handle(
  store: ports.Store,
  scope: String,
) -> Result(Bool, ports.StoreError) {
  case domain.scope_from_text(scope) {
    Ok(scope) -> store.find_scope(scope)
    // A text that names no possible scope is like one that does not exist.
    Error(_) -> Ok(False)
  }
}
