//// Slice: every version of a record without its text, and every label move.

import gleam/result
import pog.{type Connection} as _
import registry/domain
import registry/read_history/postgres
import registry/store_error

/// `scopes` are those in which the person may write.
pub type Command {
  Command(scopes: List(String), scope: String, kind: domain.Kind, name: String)
}

/// A record that the caller may not see is `NotFound`.
pub fn handle(
  database: Connection,
  command: Command,
) -> Result(domain.History, store_error.StoreError) {
  let Command(scopes:, scope:, kind:, name:) = command
  use target <- result.try(
    domain.target(scopes:, scope:, kind:, name:)
    |> result.map_error(store_error.Refused),
  )
  postgres.read(database, target)
}
