//// Slice: whether there is such a scope.

import gleam/result
import rights/domain
import rights/ports

pub fn handle(
  store: ports.Store,
  scope: String,
) -> Result(Bool, ports.StoreError) {
  case domain.scope_from_text(scope) {
    Ok(scope) ->
      store.find_scope(scope)
      |> result.map(fn(found) { found == domain.Exists })
    // A text that names no possible scope is like one that does not exist.
    Error(_) -> Ok(False)
  }
}
