//// Slice: give the index to an engine and build it from all records.

import gleam/option.{type Option}
import memory/indexing
import memory/ports

pub fn handle(
  store: ports.IndexStore,
  engine: ports.Engine,
) -> Result(Option(Int), ports.StoreError) {
  indexing.with_lease(store, indexing.build(store, engine, _))
}
