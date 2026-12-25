//// Slice: every record of one kind that belongs to the scopes of the caller,
//// with its newest version.

import gleam/list
import gleam/result
import registry/domain
import registry/ports

/// The newest version in any state, so this is only for those who write in
/// `scopes`.
pub fn handle(
  store: ports.Store,
  scopes: List(String),
  kind: domain.Kind,
) -> Result(List(domain.Listed), ports.StoreError) {
  use _ <- result.try(
    list.try_each(scopes, domain.check_identifier(_, "scopes"))
    |> result.map_error(ports.Refused),
  )
  store.list_newest(scopes, kind)
}
