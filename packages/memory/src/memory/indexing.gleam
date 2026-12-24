//// What `update_index` and `rebuild_index` share: the lease, the batches and a
//// full build. `None` always means that the index is somebody else's now, and
//// that nothing more was done.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import memory/domain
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

/// Empties the index and fills it with every record.
pub fn build(
  store: ports.IndexStore,
  engine: ports.Engine,
  lease: ports.Lease,
) -> Result(Option(domain.Built), ports.StoreError) {
  use started <- result.try(store.start(lease, engine.name))
  use <- bool.guard(when: !started, return: Ok(None))
  use _ <- result.try(asked(engine, engine.clear()))
  use filling <- result.try(store.fill(lease, engine.name))
  use <- bool.guard(when: !filling, return: Ok(None))
  fill(store, engine, lease)
}

/// Goes on with a build from the records that the engine still lacks. When it
/// breaks off, the next pass goes on from there.
pub fn fill(
  store: ports.IndexStore,
  engine: ports.Engine,
  lease: ports.Lease,
) -> Result(Option(domain.Built), ports.StoreError) {
  use refused <- result.try(catch_up(store, engine, lease))
  case refused {
    None -> Ok(None)
    Some(refused) ->
      store.finish(lease, engine.name)
      |> result.map(option.map(_, domain.Built(_, refused:)))
  }
}

/// Tells the engine about every change, until there is none. Returns the records
/// that it refused.
pub fn catch_up(
  store: ports.IndexStore,
  engine: ports.Engine,
  lease: ports.Lease,
) -> Result(Option(List(String)), ports.StoreError) {
  next_batch(Work(store:, engine:, lease:), [])
}

type Work {
  Work(store: ports.IndexStore, engine: ports.Engine, lease: ports.Lease)
}

type Outcome =
  Result(Option(List(String)), ports.StoreError)

fn next_batch(work: Work, refused: List(String)) -> Outcome {
  let Work(store:, engine:, ..) = work
  use <- holding(work)
  use changes <- result.try(store.changes(batch))
  use <- bool.guard(
    when: changes == [],
    return: Ok(Some(list.reverse(refused))),
  )
  let #(there, gone) =
    list.partition(changes, fn(change) { option.is_some(change.document) })
  // First and by themselves: no document may keep a deleted text in the index.
  use _ <- result.try(case gone {
    [] -> Ok(Nil)
    _ -> {
      let ids = list.map(gone, fn(change) { change.record_id })
      use _ <- result.try(asked(engine, engine.remove(ids)))
      store.done(gone)
    }
  })
  case there {
    [] -> next_batch(work, refused)
    [_] -> one_by_one(work, there, refused)
    _ -> {
      use <- holding(work)
      case engine.put(documents(there)) {
        Error(ports.DocumentRefused(..)) -> one_by_one(work, there, refused)
        Ok(Nil) as answer
        | Error(ports.EngineUnavailable(..)) as answer
        | Error(ports.EngineDefect(..)) as answer -> {
          use _ <- result.try(asked(engine, answer))
          use _ <- result.try(store.done(there))
          next_batch(work, refused)
        }
      }
    }
  }
}

/// Finds the document that the engine refuses, so that the others go on.
fn one_by_one(
  work: Work,
  changes: List(ports.Change),
  refused: List(String),
) -> Outcome {
  let Work(store:, engine:, ..) = work
  case changes {
    [] -> next_batch(work, refused)
    [change, ..rest] -> {
      use <- holding(work)
      case engine.put(documents([change])) {
        Error(ports.DocumentRefused(..)) -> {
          let id = change.record_id
          use <- holding(work)
          // The engine may have an older text of it.
          use _ <- result.try(asked(engine, engine.remove([id])))
          use _ <- result.try(store.refuse(change))
          one_by_one(work, rest, [id, ..refused])
          |> result.map_error(after_refusal(_, id))
        }
        Ok(Nil) as answer
        | Error(ports.EngineUnavailable(..)) as answer
        | Error(ports.EngineDefect(..)) as answer -> {
          use _ <- result.try(asked(engine, answer))
          use _ <- result.try(store.done([change]))
          one_by_one(work, rest, refused)
        }
      }
    }
  }
}

fn documents(changes: List(ports.Change)) -> List(ports.Document) {
  list.filter_map(changes, fn(change) { option.to_result(change.document, Nil) })
}

/// Each call of the engine may take half of the lease.
fn holding(
  work: Work,
  next: fn() -> Result(Option(a), ports.StoreError),
) -> Result(Option(a), ports.StoreError) {
  use held <- result.try(work.store.renew(work.lease))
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

/// The refusal is marked already, so no later pass would tell of it.
fn after_refusal(error: ports.StoreError, id: String) -> ports.StoreError {
  let told = "; before that the engine refused the record " <> id
  case error {
    ports.StoreUnavailable(detail:) -> ports.StoreUnavailable(detail <> told)
    ports.StoreDefect(detail:) -> ports.StoreDefect(detail <> told)
    ports.Refused(..) -> error
  }
}
