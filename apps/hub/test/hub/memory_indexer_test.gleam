//// The worker and the command that keep the index of the search engine.

import envoy
import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/company
import hub/hindsight_stub
import hub/memory_indexer.{Fault, Note, Trouble}
import hub/support
import memory
import people
import pog
import storage

fn remember(database: pog.Connection, text: String) -> String {
  let id = support.fresh("m")
  let assert Ok(_) =
    memory.add(
      memory.postgres(database),
      person: people.local_user.id,
      record_id: id,
      text:,
    )
  id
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
fn stop(
  worker: process.Pid,
  database: pog.Connection,
  engine: memory.Engine,
) -> Nil {
  process.unlink(worker)
  process.kill(worker)
  settled(database, engine, 100)
}

fn settled(database: pog.Connection, engine: memory.Engine, tries: Int) -> Nil {
  case memory.update_index(database, engine) == Ok(memory.Updated([])) {
    True -> Nil
    False -> {
      assert tries > 0
      process.sleep(50)
      settled(database, engine, tries - 1)
    }
  }
}

pub fn the_worker_tells_the_engine_what_changed_test() -> Nil {
  use database <- support.with_database
  let seen = process.new_subject()
  let engine = hindsight_stub.finding([], seen)
  let assert Ok(Some(_)) = memory.rebuild_index(database, engine)
  let assert Ok(worker) = memory_indexer.start(database, engine, period_ms: 50)
  let text = support.fresh("remembered")
  let _ = remember(database, text)
  assert seen_within(seen, text, 100)
  stop(worker.pid, database, engine)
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
  let _ = remember(started.data, text)
  assert memory.forget_index(started.data) == Ok(Nil)
  assert seen_within(seen, text, 100)
  stop(worker.pid, started.data, engine)
  process.send_exit(started.pid)
}

/// A pass comes every two seconds, so the log hears only what is new.
pub fn only_a_new_outcome_is_told_test() -> Nil {
  let told = memory_indexer.news
  let updated = Ok(memory.Updated([]))
  let stuck = Ok(memory.NeedsRebuild)
  let away = Error(memory.TryAgain("engine hindsight: search: timeout"))
  assert told(None, updated) == None
  assert told(Some(updated), updated) == None
  let assert Some(Fault(text)) = told(Some(updated), stuck)
  assert string.contains(text, "rebuild-memory-index")
  assert told(Some(stuck), stuck) == None
  let assert Some(Trouble(text)) = told(None, away)
  assert string.contains(text, "timeout")
  let assert Some(Fault(text)) =
    told(Some(away), Error(memory.Failed("put: status 401")))
  assert string.contains(text, "put: status 401")
  let assert Some(Note(_)) = told(Some(away), updated)
  assert told(Some(updated), Ok(memory.Busy)) == None
}

/// The next pass leaves them out, so each refusal is news.
pub fn every_refused_record_is_told_test() -> Nil {
  let told = memory_indexer.news
  let refused = Ok(memory.Updated(["m-1", "m-2"]))
  use last <- list.each([None, Some(Ok(memory.Updated([]))), Some(refused)])
  let assert Some(Trouble(text)) = told(last, refused)
  assert string.contains(text, "m-1, m-2")
  // The server may have refused them, and a correction does not help then.
  assert string.contains(text, "rebuild-memory-index")
  assert told(Some(refused), Ok(memory.Updated([]))) == None
}

/// The hub works on the index every two seconds, so the command has to wait.
pub fn the_command_waits_for_a_hub_that_works_test() -> Nil {
  use database <- support.with_database
  let asked = process.new_subject()
  let hub = hindsight_stub.slow(1500, asked)
  assert memory.forget_index(database) == Ok(Nil)
  process.spawn(fn() { memory.update_index(database, hub) })
  let assert Ok(_) = process.receive(asked, within: 5000)
  let engine = hindsight_stub.finding([], process.new_subject())
  assert memory_indexer.rebuild(database, engine, [], patience: 0)
    == Error(memory_indexer.HubAtWork)
  let assert Ok(_) = memory_indexer.rebuild(database, engine, [], patience: 60)
  Nil
}

pub fn the_command_tells_what_was_refused_test() -> Nil {
  use database <- support.with_database
  let text = support.fresh("remembered")
  let id = remember(database, text)
  let assert Ok(told) =
    memory_indexer.rebuild(
      database,
      hindsight_stub.refusing_text(text),
      [],
      patience: 0,
    )
  assert string.ends_with(told, ", 1 of them refused by the engine: " <> id)
  assert !string.contains(told, text)
}

pub fn the_command_builds_the_index_test() -> Nil {
  use database <- support.with_database
  let text = support.fresh("remembered")
  let _ = remember(database, text)
  let seen = process.new_subject()
  let assert Ok(told) =
    memory_indexer.rebuild(
      database,
      hindsight_stub.finding([], seen),
      [],
      patience: 0,
    )
  assert string.starts_with(told, "memory index: hindsight, ")
  assert string.ends_with(told, " records")
  assert told != "memory index: hindsight, 0 records"
  assert seen_within(seen, text, 0)
}

pub fn a_command_that_failed_says_why_test() -> Nil {
  use database <- support.with_database
  let assert Error(failure) =
    memory_indexer.rebuild(
      database,
      hindsight_stub.refusing(401),
      [],
      patience: 0,
    )
  let told = memory_indexer.not_rebuilt_to_string(failure)
  assert string.contains(told, "clear: status 401")
  let assert Error(failure) =
    memory_indexer.rebuild(
      database,
      hindsight_stub.refusing(503),
      [],
      patience: 0,
    )
  let told = memory_indexer.not_rebuilt_to_string(failure)
  assert string.contains(told, "clear: status 503")
}

fn rebuilt(
  database: pog.Connection,
  others: List(Result(memory.Engine, company.Problem)),
) -> String {
  let engine = hindsight_stub.finding([], process.new_subject())
  let assert Ok(told) =
    memory_indexer.rebuild(database, engine, others, patience: 60)
  // The new index works, whatever became of the others.
  assert memory.search(
      database,
      engine,
      person: people.local_user.id,
      where: memory.Everywhere,
      query: "tea",
      limit: 5,
    )
    == Ok([])
  told
}

/// Never two indexes: what was left behind keeps no text.
pub fn the_command_clears_the_engine_that_was_left_test() -> Nil {
  use database <- support.with_database
  let seen = process.new_subject()
  let left = hindsight_stub.finding([], seen)
  let told = rebuilt(database, [Ok(left)])
  assert string.ends_with(
    told,
    "\nmemory index: hindsight holds no records now",
  )
  // The bank is deleted and made anew, empty.
  assert process.receive(seen, within: 0) == Ok("")
  assert process.receive(seen, within: 0) == Ok("{}")
  assert !string.contains(rebuilt(database, []), "\n")
}

pub fn an_engine_that_cannot_be_cleared_is_told_test() -> Nil {
  use database <- support.with_database
  let dead =
    memory.hindsight(
      url: "http://127.0.0.1:1",
      key: string.repeat("h", 32),
      timeout_ms: 2000,
    )
  let told = rebuilt(database, [Ok(dead)])
  assert string.contains(told, "WARNING")
  assert string.contains(told, "may still hold texts of records")
  assert string.contains(told, "clear: no connection")
  assert string.contains(told, "run rebuild-memory-index again")
  assert string.contains(told, "memory-index")

  let told =
    rebuilt(database, [Error(company.Missing("KUMONREN_HINDSIGHT_KEY"))])
  assert string.contains(told, "WARNING")
  assert string.contains(told, "KUMONREN_HINDSIGHT_KEY is not set")
}

/// Until the new index is ready, the old one is the only one.
pub fn a_build_that_failed_leaves_the_other_engine_alone_test() -> Nil {
  use database <- support.with_database
  let seen = process.new_subject()
  let left = hindsight_stub.finding([], seen)
  let assert Error(_) =
    memory_indexer.rebuild(
      database,
      hindsight_stub.refusing(503),
      [Ok(left)],
      patience: 0,
    )
  assert process.receive(seen, within: 0) == Error(Nil)
}
