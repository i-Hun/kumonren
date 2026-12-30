//// Slice: every record of one kind that belongs to the scopes of the caller,
//// with its newest version.

import gleam/list
import gleam/result
import pog.{type Connection} as _
import registry/domain
import registry/list_newest/postgres
import registry/store_error

/// The newest version in any state, so this is only for those who write in
/// `scopes`.
pub fn handle(
  database: Connection,
  scopes: List(String),
  kind: domain.Kind,
) -> Result(List(domain.Listed), store_error.StoreError) {
  use _ <- result.try(
    list.try_each(scopes, domain.check_identifier(_, "scopes"))
    |> result.map_error(store_error.Refused),
  )
  postgres.list(database, scopes, kind)
}
