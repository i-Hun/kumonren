//// What `update_index` and `rebuild_index` share: the lease, the batches and a
//// full build. `None` always means that the index is somebody else's now, and
//// that nothing more was done.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import memory/domain
import memory/index_store/postgres as index_store
import memory/ports
import pog.{type Connection}

const batch = 50

/// Works under the lease of the index and gives it back, whatever happened.
pub fn with_lease(
  database: Connection,
  work: fn(ports.Lease) -> Result(Option(a), ports.StoreError),
) -> Result(Option(a), ports.StoreError) {
  use lease <- result.try(index_store.take(database))
  case lease {
    None -> Ok(None)
    Some(lease) -> {
      let outcome = work(lease)
      // A lease that cannot be given back ends by itself.
      let _ = index_store.release(database, lease)
      outcome
    }
  }
}

/// Empties the index and fills it with the records in the engine's audience.
pub fn build(
  database: Connection,
  engine: ports.Engine,
  lease: ports.Lease,
) -> Result(Option(domain.Built), ports.StoreError) {
  use started <- result.try(index_store.start(database, lease, engine.name))
  use <- bool.guard(when: started == ports.Lost, return: Ok(None))
  use _ <- result.try(asked(engine, engine.clear()))
  use filling <- result.try(index_store.fill(database, lease, engine.name))
  use <- bool.guard(when: filling == ports.Lost, return: Ok(None))
  fill(database, engine, lease)
}

/// Goes on with a build from the records that the engine still lacks. When it
/// breaks off, the next pass goes on from there.
pub fn fill(
  database: Connection,
  engine: ports.Engine,
  lease: ports.Lease,
) -> Result(Option(domain.Built), ports.StoreError) {
  use refused <- result.try(catch_up(database, engine, lease))
  case refused {
    None -> Ok(None)
    Some(refused) ->
      index_store.finish(database, lease, engine.name)
      |> result.map(option.map(_, domain.Built(_, refused:)))
  }
}

/// Tells the engine about every change, until there is none. Returns the records
/// that it refused.
pub fn catch_up(
  database: Connection,
  engine: ports.Engine,
  lease: ports.Lease,
) -> Result(Option(List(String)), ports.StoreError) {
  next_batch(Work(database:, engine:, lease:), [])
  |> result.map_error(fn(broken) {
    after_refusals(broken.error, list.reverse(broken.refused))
  })
}

type Work {
  Work(database: Connection, engine: ports.Engine, lease: ports.Lease)
}

/// An error, and the records that the engine had refused before it.
type Broken {
  Broken(error: ports.StoreError, refused: List(String))
}

type Outcome =
  Result(Option(List(String)), Broken)

fn next_batch(work: Work, refused: List(String)) -> Outcome {
  let Work(database:, engine:, ..) = work
  use <- holding(work, refused)
  use changes <- attempt(index_store.changes(database, batch), refused)
  use <- bool.guard(
    when: changes == [],
    return: Ok(Some(list.reverse(refused))),
  )
  let #(there, gone) =
    list.partition(changes, fn(change) { option.is_some(change.document) })
  // All deletions, before any document: the store gives them first, so that no
  // failing document keeps a deleted text in the index.
  let removed = case gone {
    [] -> Ok(Nil)
    _ -> {
      // A deletion has only an opaque id. In a personal bank a team id is
      // absent; removing a missing id is a no-op.
      let ids = list.map(gone, fn(change) { change.record_id })
      use _ <- result.try(asked(engine, engine.remove(ids)))
      index_store.done(database, gone)
    }
  }
  use _ <- attempt(removed, refused)
  use there <- attempt(eligible(work, there), refused)
  case there {
    [] -> next_batch(work, refused)
    [_] -> one_by_one(work, there, refused)
    _ -> {
      use <- holding(work, refused)
      case engine.put(documents(there)) {
        Error(ports.DocumentRefused(..)) -> one_by_one(work, there, refused)
        Ok(Nil) as answer
        | Error(ports.EngineUnavailable(..)) as answer
        | Error(ports.EngineDefect(..)) as answer -> {
          use _ <- attempt(asked(engine, answer), refused)
          use _ <- attempt(index_store.done(database, there), refused)
          next_batch(work, refused)
        }
      }
    }
  }
}

fn eligible(
  work: Work,
  changes: List(ports.Change),
) -> Result(List(ports.Change), ports.StoreError) {
  case work.engine.audience {
    ports.AllRecords -> Ok(changes)
    ports.PersonalRecords -> {
      let #(personal, skipped) =
        list.partition(changes, fn(change) {
          case change.document {
            Some(document) -> domain.is_person_scope(document.scope)
            None -> False
          }
        })
      case skipped {
        [] -> Ok(personal)
        _ ->
          index_store.done(work.database, skipped) |> result.replace(personal)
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
  let Work(database:, engine:, ..) = work
  case changes {
    [] -> next_batch(work, refused)
    [change, ..rest] -> {
      use <- holding(work, refused)
      case engine.put(documents([change])) {
        Error(ports.DocumentRefused(..)) -> {
          let id = change.record_id
          use <- holding(work, refused)
          // The engine may have an older text of it.
          use _ <- attempt(asked(engine, engine.remove([id])), refused)
          use _ <- attempt(index_store.refuse(database, change), refused)
          one_by_one(work, rest, [id, ..refused])
        }
        Ok(Nil) as answer
        | Error(ports.EngineUnavailable(..)) as answer
        | Error(ports.EngineDefect(..)) as answer -> {
          use _ <- attempt(asked(engine, answer), refused)
          use _ <- attempt(index_store.done(database, [change]), refused)
          one_by_one(work, rest, refused)
        }
      }
    }
  }
}

fn attempt(
  result: Result(a, ports.StoreError),
  refused: List(String),
  next: fn(a) -> Outcome,
) -> Outcome {
  case result {
    Ok(value) -> next(value)
    Error(error) -> Error(Broken(error:, refused:))
  }
}

fn documents(changes: List(ports.Change)) -> List(ports.Document) {
  list.filter_map(changes, fn(change) { option.to_result(change.document, Nil) })
}

/// Each call of the engine may take half of the lease.
fn holding(
  work: Work,
  refused: List(String),
  next: fn() -> Outcome,
) -> Outcome {
  use held <- attempt(index_store.renew(work.database, work.lease), refused)
  case held {
    ports.Held -> next()
    ports.Lost -> Ok(None)
  }
}

fn asked(
  engine: ports.Engine,
  answer: Result(Nil, ports.EngineError),
) -> Result(Nil, ports.StoreError) {
  result.map_error(answer, ports.engine_failed(engine, _))
}

/// The refusals are marked already, so no later pass would tell of them.
fn after_refusals(
  error: ports.StoreError,
  ids: List(String),
) -> ports.StoreError {
  use <- bool.guard(when: ids == [], return: error)
  let told =
    "; before that the engine refused these records: " <> string.join(ids, ", ")
  case error {
    ports.StoreUnavailable(detail:) -> ports.StoreUnavailable(detail <> told)
    ports.StoreDefect(detail:) -> ports.StoreDefect(detail <> told)
    ports.Refused(..) -> error
  }
}
