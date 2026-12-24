//// What `update_index` and `rebuild_index` share: the lease, the batches and a
//// full build. `None` always means that the index is somebody else's now, and
//// that nothing more was done.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import memory/ports

const batch = 50

/// Works under the lease of the index and gives it back, whatever happened.
pub fn with_lease(
  store: ports.IndexStore,
  work: fn(ports.Lease) -> Result(Option(a), ports.StoreError),
) -> Result(Option(a), ports.StoreError) {
  use lease <- result.try(store.take())
  case lease {
    None -> Ok(None)
    Some(lease) -> {
      let outcome = work(lease)
      // A lease that cannot be given back ends by itself.
      let _ = store.release(lease)
      outcome
    }
  }
}

/// Fills an empty index with every record and returns their number. When it
/// breaks off, the index is not ready and the next pass builds it again.
pub fn build(
  store: ports.IndexStore,
  engine: ports.Engine,
  lease: ports.Lease,
) -> Result(Option(Int), ports.StoreError) {
  use started <- result.try(store.start(lease, engine.name))
  use <- bool.guard(when: !started, return: Ok(None))
  use _ <- result.try(asked(engine, engine.clear()))
  use emptied <- result.try(catch_up(store, engine, lease))
  case emptied {
    None -> Ok(None)
    Some(Nil) -> store.finish(lease, engine.name)
  }
}

/// Tells the engine about every change, until there is none.
pub fn catch_up(
  store: ports.IndexStore,
  engine: ports.Engine,
  lease: ports.Lease,
) -> Result(Option(Nil), ports.StoreError) {
  use <- holding(store, lease)
  use changes <- result.try(store.changes(batch))
  use <- bool.guard(when: changes == [], return: Ok(Some(Nil)))
  let #(documents, gone) =
    list.map(changes, fn(change) {
      option.to_result(change.document, change.record_id)
    })
    |> result.partition
  use _ <- result.try(case documents {
    [] -> Ok(Nil)
    _ -> asked(engine, engine.put(documents))
  })
  // Each call of the engine may take half of the lease.
  use <- holding(store, lease)
  use _ <- result.try(case gone {
    [] -> Ok(Nil)
    _ -> asked(engine, engine.remove(gone))
  })
  use _ <- result.try(store.done(changes))
  catch_up(store, engine, lease)
}

fn holding(
  store: ports.IndexStore,
  lease: ports.Lease,
  next: fn() -> Result(Option(a), ports.StoreError),
) -> Result(Option(a), ports.StoreError) {
  use held <- result.try(store.renew(lease))
  case held {
    True -> next()
    False -> Ok(None)
  }
}

fn asked(
  engine: ports.Engine,
  answer: Result(Nil, ports.EngineError),
) -> Result(Nil, ports.StoreError) {
  result.map_error(answer, ports.engine_failed(engine, _))
}
