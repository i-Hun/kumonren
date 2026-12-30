//// Slice: bring the index up to date. An index that nobody has is built here
//// too, and a build that broke off goes on.

import gleam/option.{None, Some}
import gleam/result
import memory/domain
import memory/indexing
import memory/ports
import pog.{type Connection} as _

/// One pass, under the lease of the index.
pub fn handle(
  database: Connection,
  engine: ports.Engine,
) -> Result(domain.Pass, ports.StoreError) {
  indexing.with_lease(database, fn(lease) {
    let updated = fn(built: domain.Built) { domain.Updated(built.refused) }
    case lease.state {
      ports.IndexState(engine: Some(name), ..) if name != engine.name ->
        Ok(Some(domain.NeedsRebuild))
      ports.IndexState(engine: Some(_), stage: domain.Ready) ->
        indexing.catch_up(database, engine, lease)
        |> result.map(option.map(_, domain.Updated))
      ports.IndexState(engine: Some(_), stage: domain.Filling) ->
        indexing.fill(database, engine, lease)
        |> result.map(option.map(_, updated))
      ports.IndexState(engine: None, ..)
      | ports.IndexState(engine: Some(_), stage: domain.Empty) ->
        indexing.build(database, engine, lease)
        |> result.map(option.map(_, updated))
    }
  })
  |> result.map(option.unwrap(_, domain.Busy))
}
