//// Slice: give the index to an engine and build it from the records it takes.

import gleam/option.{type Option}
import memory/domain
import memory/indexing
import memory/ports
import pog.{type Connection} as _

/// `None`: somebody else works on the index.
pub fn handle(
  database: Connection,
  engine: ports.Engine,
) -> Result(Option(domain.Built), ports.StoreError) {
  indexing.with_lease(database, indexing.build(database, engine, _))
}
