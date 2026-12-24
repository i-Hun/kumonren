//// Slice: bring the index up to date. An index that nobody has, or whose build
//// broke off, is built here too.

import gleam/option.{None, Some}
import gleam/result
import memory/domain
import memory/indexing
import memory/ports

pub fn handle(
  store: ports.IndexStore,
  engine: ports.Engine,
) -> Result(domain.Pass, ports.StoreError) {
  indexing.with_lease(store, fn(lease) {
    case lease.state {
      ports.IndexState(engine: Some(name), ..) if name != engine.name ->
        Ok(Some(domain.NeedsRebuild))
      ports.IndexState(engine: Some(_), ready: True) ->
        indexing.catch_up(store, engine, lease)
        |> result.map(option.map(_, fn(_) { domain.Updated }))
      ports.IndexState(engine: None, ..)
      | ports.IndexState(engine: Some(_), ready: False) ->
        indexing.build(store, engine, lease)
        |> result.map(option.map(_, fn(_) { domain.Updated }))
    }
  })
  |> result.map(option.unwrap(_, domain.Busy))
}
