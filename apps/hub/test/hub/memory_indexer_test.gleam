//// The worker and the command that keep the index of the search engine.

import envoy
import gleam/erlang/process.{type Subject}
import gleam/option.{None, Some}
import gleam/string
import hub/hindsight_stub
import hub/memory_indexer.{Fault, Note, Trouble}
import hub/support
import memory
import people
import pog
import storage

fn remember(db: pog.Connection, text: String) -> Nil {
  let assert Ok(_) =
    memory.add(
      memory.postgres(db),
      person: people.local_user.id,
      record_id: support.fresh("m"),
      text:,
    )
  Nil
}

fn seen_within(seen: Subject(String), text: String, tries: Int) -> Bool {
  case process.receive(seen, within: 100), tries {
    Ok(body), _ -> string.contains(body, text) || seen_within(seen, text, tries)
    Error(Nil), 0 -> False
    Error(Nil), _ -> seen_within(seen, text, tries - 1)
  }
}

/// Its last pass goes on without it. Wait for the end, or it would hold the
/// index while other tests run.
fn stop(worker: process.Pid, db: pog.Connection, engine: memory.Engine) -> Nil {
  process.unlink(worker)
  process.kill(worker)
  settled(db, engine, 100)
}

fn settled(db: pog.Connection, engine: memory.Engine, tries: Int) -> Nil {
  case memory.update_index(db, engine) == Ok(memory.Updated) {
    True -> Nil
    False -> {
      assert tries > 0
      process.sleep(50)
      settled(db, engine, tries - 1)
    }
  }
}

pub fn the_worker_tells_the_engine_what_changed_test() -> Nil {
  use db <- support.with_database
  let seen = process.new_subject()
  let engine = hindsight_stub.finding([], seen)
  let assert Ok(Some(_)) = memory.rebuild_index(db, engine)
  let assert Ok(worker) = memory_indexer.start(db, engine, period_ms: 50)
  let text = support.fresh("remembered")
  remember(db, text)
  assert seen_within(seen, text, 100)
  stop(worker.pid, db, engine)
}

/// Without a pool even the call of the database crashes.
pub fn the_worker_outlives_the_database_test() -> Nil {
  let name = process.new_name("late_index_pool")
  let seen = process.new_subject()
  let engine = hindsight_stub.finding([], seen)
  let assert Ok(worker) =
    memory_indexer.start(pog.named_connection(name), engine, period_ms: 50)
  process.sleep(200)
  assert process.is_alive(worker.pid)

  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(pool) = storage.pool(name, url, 1)
  let assert Ok(started) = pog.start(pool)
  let text = support.fresh("remembered")
  remember(started.data, text)
  assert memory.forget_index(started.data) == Ok(Nil)
  assert seen_within(seen, text, 100)
  stop(worker.pid, started.data, engine)
}

/// A pass comes every two seconds, so the log hears only what is new.
pub fn only_a_new_outcome_is_told_test() -> Nil {
  let told = memory_indexer.news
  let updated = Ok(memory.Updated)
  let stuck = Ok(memory.NeedsRebuild)
  let away = Error(memory.TryAgain)
  assert told(None, updated) == None
  assert told(Some(updated), updated) == None
  let assert Some(Fault(text)) = told(Some(updated), stuck)
  assert string.contains(text, "rebuild-memory-index")
  assert told(Some(stuck), stuck) == None
  let assert Some(Trouble(_)) = told(None, away)
  let assert Some(Fault(text)) =
    told(Some(away), Error(memory.Failed("put: status 401")))
  assert string.contains(text, "put: status 401")
  let assert Some(Note(_)) = told(Some(away), updated)
  assert told(Some(updated), Ok(memory.Busy)) == None
}

pub fn the_command_builds_the_index_test() -> Nil {
  use db <- support.with_database
  let text = support.fresh("remembered")
  remember(db, text)
  let seen = process.new_subject()
  let assert Ok(told) =
    memory_indexer.rebuild(db, hindsight_stub.finding([], seen))
  assert string.starts_with(told, "memory index: hindsight, ")
  assert string.ends_with(told, " records")
  assert told != "memory index: hindsight, 0 records"
  assert seen_within(seen, text, 0)
}

pub fn a_command_that_failed_says_why_test() -> Nil {
  use db <- support.with_database
  let assert Error(told) =
    memory_indexer.rebuild(db, hindsight_stub.refusing(401))
  assert string.contains(told, "clear: status 401")
  let assert Error(told) =
    memory_indexer.rebuild(db, hindsight_stub.refusing(503))
  assert string.contains(told, "no answer")
}
