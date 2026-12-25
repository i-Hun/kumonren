//// Slice: every version of a record without its text, and every label move.

import gleam/result
import registry/domain
import registry/ports

/// `scopes` are those in which the person may write.
pub type Command {
  Command(scopes: List(String), scope: String, kind: domain.Kind, name: String)
}

/// A record that the caller may not see is `NotFound`.
pub fn handle(
  store: ports.Store,
  command: Command,
) -> Result(domain.History, ports.StoreError) {
  let Command(scopes:, scope:, kind:, name:) = command
  use target <- result.try(
    domain.target(scopes:, scope:, kind:, name:)
    |> result.map_error(ports.Refused),
  )
  store.read_history(target)
}
