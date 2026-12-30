//// Check what can turn on while holding the catalog writer's server lock.

import gleam/option.{type Option, None, Some}
import gleam/result
import mcp_hub/catalog.{type Entry}
import mcp_hub/catalog_store/sql
import mcp_hub/ports
import mcp_hub/store
import pog
import storage

pub fn check(
  transaction: pog.Connection,
  entry: Entry,
  reviewed: Option(String),
  current: fn() -> Result(String, ports.StoreError),
) -> Result(ports.Switched, ports.StoreError) {
  use found <- result.try(
    sql.lock_server(transaction, entry.name)
    |> result.map_error(fn(error) { store.failure(storage.failure(error)) }),
  )
  case found.rows, reviewed {
    [row], _ if row.scope != entry.scope -> Ok(ports.NoServer)
    [row], _ if !row.distribution_managed -> Ok(ports.Switched)
    [_], None -> Ok(ports.ReviewRequired)
    [_], Some(reviewed) -> {
      use actual <- result.map(current())
      case actual == reviewed {
        True -> ports.Switched
        False -> ports.ReviewedDefinitionChanged
      }
    }
    _, _ -> Ok(ports.NoServer)
  }
}
