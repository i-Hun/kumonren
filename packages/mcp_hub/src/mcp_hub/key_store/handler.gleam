//// Deletes the shared key of a server.

import mcp_hub/catalog.{type Entry}
import mcp_hub/key_store/postgres
import mcp_hub/ports
import pog.{type Connection} as _

pub fn forget(
  database: Connection,
  entry: Entry,
  person: String,
) -> Result(ports.KeyRemoval, ports.StoreError) {
  postgres.forget(database, entry, person)
}
