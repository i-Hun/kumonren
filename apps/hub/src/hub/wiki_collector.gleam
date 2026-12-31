//// A supervised pass takes at most one personal memory revision and one
//// pending input. Nothing holds a database connection over the paid call.

import gleam/bool
import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/option.{None, Some}
import gleam/otp/actor
import gleam/otp/supervision
import gleam/result
import hub/context.{type Context, Context}
import hub/erase
import hub/private_input
import hub/web_providers
import hub/wiki_extract
import hub/wiki_model
import hub/wiki_route
import memory
import memory_erasure
import model_erasure
import people
import pog
import storage
import wiki
import wiki_collection.{type Job} as collection
import wisp

const every_ms = 5000

pub fn supervised(context: Context) -> supervision.ChildSpecification(Nil) {
  supervision.worker(fn() {
    actor.new_with_initialiser(1000, fn(tick: Subject(Nil)) {
      process.send_after(tick, every_ms, Nil)
      actor.initialised(tick) |> Ok
    })
    |> actor.on_message(fn(tick, _) {
      let name = "personal wiki collection interrupted"
      web_providers.pass(context, name, fn(context) {
        case pass(context) {
          Ok(_) -> Nil
          Error(_) -> wisp.log_warning("personal wiki collection unavailable")
        }
      })
      process.send_after(tick, every_ms, Nil)
      actor.continue(tick)
    })
    |> actor.start
  })
}

/// The cursor moves even over an unsafe record, but never past a failed write.
fn scan(database: pog.Connection) -> Result(Nil, storage.Failure) {
  use transaction <- storage.transaction(database, on_failure: fn(failure) {
    failure
  })
  use chosen <- result.try(collection.scan(transaction))
  case chosen {
    None -> Ok(Nil)
    Some(cursor) -> {
      use found <- result.try(memory.next_personal(
        transaction,
        cursor.person,
        cursor.revision,
        cursor.record_id,
      ))
      case found {
        None -> collection.advance(transaction, cursor, None)
        Some(#(revision, id, text)) -> {
          // A later revision invalidates even a pending or in-flight reading
          // of the original. Do this also when the new text fails screening.
          use Nil <- result.try(erase.memory_evidence(transaction, [id]))
          let screened = case wiki_extract.safe(text) {
            True -> Some(text)
            False -> None
          }
          collection.advance(
            transaction,
            collection.Cursor(cursor.person, revision, id),
            screened,
          )
        }
      }
    }
  }
}

/// Returns the number of changes committed, not the number proposed.
pub fn pass(context: Context) -> Result(Int, storage.Failure) {
  use Nil <- result.try(scan(context.database))
  use found <- result.try(collection.claim(context.database))
  case found {
    None -> Ok(0)
    Some(job) -> collect(context, job)
  }
}

/// Both admissions use the correction lock order: switch, revision, evidence.
pub fn active(
  transaction: pog.Connection,
  job: Job,
) -> Result(Bool, storage.Failure) {
  use allowed <- result.try(case job.person == people.local_user.id {
    True -> Ok(True)
    False ->
      people.is_active(people.in_transaction(transaction), job.person)
      |> result.replace_error(storage.Unavailable)
  })
  use <- bool.guard(!allowed, Ok(False))
  use Nil <- result.try(case job.record_id {
    "" -> Ok(Nil)
    _ -> collection.lock_memory(transaction, job.person)
  })
  use live <- result.try(current(transaction, job))
  use <- bool.guard(!live, Ok(False))
  collection.active(transaction, job)
}

fn collect(context: Context, job: Job) -> Result(Int, storage.Failure) {
  let database = context.database
  use live <- result.try(case job.record_id {
    "" -> current(database, job)
    _ -> Ok(True)
  })
  use <- bool.lazy_guard(!live, fn() { finish(database, job, 0, []) })
  let answers =
    model_erasure.while_present(database, context.answers, fn(transaction) {
      use live <- result.try(current(transaction, job))
      case live {
        False -> Ok(False)
        True -> collection.present(transaction, job)
      }
    })
  use route <- result.try(wiki_route.choose(Context(..context, answers:), job))
  case route {
    wiki_route.Ask(reader) -> ask(database, reader, job)
    // The claim hides the item for some minutes, then it is looked at again.
    wiki_route.Wait -> {
      wisp.log_warning("personal wiki waits for its chosen model")
      Ok(0)
    }
    wiki_route.Gone -> {
      wisp.log_warning("personal wiki skipped a text whose model is gone")
      finish(database, job, 0, [])
    }
  }
}

fn ask(
  database: pog.Connection,
  reader: Context,
  job: Job,
) -> Result(Int, storage.Failure) {
  case wiki_model.ask(reader, job.person, job.key, job.text, active(_, job)) {
    Ok(#(facts, tokens)) -> finish(database, job, tokens, facts)
    Error(wiki_model.Unavailable) -> retry(database, job)
    Error(wiki_model.Outage(refused)) -> {
      use Nil <- result.try(collection.postpone(
        database,
        job,
        outage_minutes(refused),
      ))
      retry(database, job)
    }
    Error(wiki_model.AdmissionLost) ->
      collection.release(database, job) |> result.replace(0)
    Error(wiki_model.SettledWithoutAnswer(tokens)) -> {
      wisp.log_warning("personal wiki request settled without a saved answer")
      finish(database, job, tokens, [])
    }
    Error(wiki_model.Refused(_)) -> {
      wisp.log_warning("personal wiki model request refused")
      finish(database, job, 0, [])
    }
  }
}

/// A key has a limited number of sends, so the gaps grow to outlast a longer
/// outage without spending all of them early.
fn outage_minutes(refused: Int) -> Int {
  case refused {
    count if count <= 3 -> 5
    count if count <= 6 -> 60
    _ -> 360
  }
}

/// Retry a live source with its original payment key.
fn retry(database: pog.Connection, job: Job) -> Result(Int, storage.Failure) {
  use live <- result.try(current(database, job))
  case live {
    True -> Error(storage.Unavailable)
    False -> finish(database, job, 0, [])
  }
}

fn current(
  database: pog.Connection,
  job: Job,
) -> Result(Bool, storage.Failure) {
  case job.record_id {
    "" ->
      private_input.named_at(database, job.session_id, job.source_at)
      |> result.map(fn(named) { !named })
    id -> memory_erasure.current(database, job.person, id, job.revision)
  }
}

fn finish(
  database: pog.Connection,
  job: Job,
  tokens: Int,
  facts: List(wiki_extract.Fact),
) -> Result(Int, storage.Failure) {
  let commit = collection.finish(_, job, tokens, save(_, job, facts))
  case job.record_id {
    "" ->
      collection.finish(database, job, tokens, fn(transaction) {
        use live <- result.try(current(transaction, job))
        use <- bool.guard(!live, Ok(0))
        save(transaction, job, facts)
      })
    id -> {
      // Same lock order as correction: switch, revision, evidence. If a
      // rescan has already replaced this job, never retract its successor.
      use transaction <- storage.transaction(database, on_failure: fn(failure) {
        failure
      })
      use Nil <- result.try(collection.lock_memory(transaction, job.person))
      use live <- result.try(current(transaction, job))
      case live {
        True -> commit(transaction)
        False -> {
          use present <- result.try(collection.present(transaction, job))
          case present {
            False -> Ok(0)
            True ->
              erase.memory_evidence(transaction, [id]) |> result.replace(0)
          }
        }
      }
    }
  }
}

fn save(
  transaction: pog.Connection,
  job: Job,
  facts: List(wiki_extract.Fact),
) -> Result(Int, storage.Failure) {
  let scope = "personal/" <> job.person
  use count, fact <- list.try_fold(facts, 0)
  let subject = wiki.Subject(scope, fact.kind, "", fact.title)
  case wiki.collect(transaction, subject, fact.text, job.source, fact.topic) {
    Ok(True) -> Ok(count + 1)
    Ok(False) -> Ok(count)
    Error(wiki.Failed(failure)) -> Error(failure)
    Error(wiki.Invalid(_))
    | Error(wiki.NotFound)
    | Error(wiki.Overtaken)
    | Error(wiki.Exists(_))
    | Error(wiki.Deleted) ->
      Error(storage.Defect("invalid personal wiki evidence"))
  }
}
