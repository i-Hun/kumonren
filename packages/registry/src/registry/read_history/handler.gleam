//// Slice: every version of a record without its text, and every label move.

import gleam/result
import registry/domain
import registry/ports

pub type Command {
  Command(scopes: List(String), scope: String, kind: domain.Kind, name: String)
}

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
