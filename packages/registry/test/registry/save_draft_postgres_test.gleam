//// The save slice on a real PostgreSQL. `DATABASE_URL` must point at a
//// disposable database with every migration applied.

import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/option.{type Option, Some}
import pog
import registry
import registry/database
import registry/database/sql

fn change(
  store: registry.Store,
  record: registry.Record,
  body: String,
  seen: Option(String),
  person: String,
) -> Result(registry.Outcome, registry.Refusal) {
  registry.save_draft(
    store,
    scopes: [record.scope],
    record:,
    version: 1,
    body:,
    seen:,
    person:,
  )
}

fn records(database: pog.Connection, record: registry.Record) -> Int {
  let assert Ok(pog.Returned(rows: [row], ..)) =
    sql.count_resources(database, record.scope)
  row.found
}

pub fn equal_first_drafts_at_once_are_one_version_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  let answers =
    database.at_once(list.repeat(
      fn() { database.start(store, record, 1, "a") },
      20,
    ))
  assert list.count(answers, fn(answer) { answer == Ok(registry.Done) }) == 1
  assert list.count(answers, fn(answer) { answer == Ok(registry.Repeated) })
    == 19
  assert database.states(store, record) == [#(1, registry.Draft)]
}

pub fn a_second_draft_at_the_same_moment_is_refused_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  database.publish(store, record, 1, "a")
  let answers =
    database.at_once([
      fn() { database.start(store, record, 2, "b") },
      fn() { database.start(store, record, 2, "c") },
    ])
  assert list.contains(answers, Ok(registry.Done))
  assert list.contains(answers, Error(registry.DraftExists(2)))
  assert database.start(store, record, 3, "d") == Error(registry.DraftExists(2))
  assert database.states(store, record)
    == [#(1, registry.Published), #(2, registry.Draft)]
}

pub fn two_people_do_not_overwrite_each_other_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  let assert Ok(registry.Done) = database.start(store, record, 1, "a")
  let seen = Some(database.digest("a"))
  let answers =
    database.at_once([
      fn() { change(store, record, "b", seen, "ann") },
      fn() { change(store, record, "c", seen, "bob") },
    ])
  let #(body, author) = case answers {
    [Ok(registry.Done), Error(registry.TextChanged)] -> #("b", "ann")
    [Error(registry.TextChanged), Ok(registry.Done)] -> #("c", "bob")
    _ -> #("", "")
  }
  assert database.text(store, record, registry.Numbered(1)) == Ok(body)
  let assert [version] = database.history(store, record).versions
  assert #(version.author, version.changed_by, version.sha256)
    == #(author, author, database.digest(body))
}

pub fn a_published_version_never_changes_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  database.publish(store, record, 1, "a")
  assert change(store, record, "b", Some(database.digest("a")), "ann")
    == Error(registry.WrongState(registry.Published))
  // Nor past the rules of the module.
  let assert Error(pog.PostgresqlError(..)) =
    sql.change_body(database, record.scope, "b")
  let assert Error(pog.PostgresqlError(..)) =
    sql.force_state(database, record.scope, 1, "draft")
  assert database.text(store, record, registry.Numbered(1)) == Ok("a")
  // Only erasure takes a scope away, and then whole.
  let assert Ok(erased) = registry.erase_scope(database, record.scope)
  assert erased == [database.digest("a")]
  assert registry.erase_scope(database, record.scope) == Ok([])
}

pub fn a_version_in_review_keeps_its_text_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  let assert Ok(_) = database.start(store, record, 1, "a")
  let assert Ok(_) = database.step(store, record, 1, "a", registry.Submit)
  assert change(store, record, "b", Some(database.digest("a")), "ann")
    == Error(registry.WrongState(registry.InReview))
  let assert Error(pog.PostgresqlError(..)) =
    sql.change_body(database, record.scope, "b")
  assert database.text(store, record, registry.Numbered(1)) == Ok("a")
}

pub fn the_database_keeps_one_draft_and_true_digests_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  let assert Ok(_) = database.start(store, record, 1, "a")
  let assert Error(pog.ConstraintViolated(constraint: "version_one_draft", ..)) =
    sql.insert_version(database, record.scope, 2, "draft")
  let assert Error(pog.ConstraintViolated(
    constraint: "version_digest_matches_body",
    ..,
  )) = sql.change_digest(database, record.scope)
  Nil
}

pub fn a_refused_first_draft_leaves_no_record_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  assert database.start(store, record, 2, "a")
    == Error(registry.VersionNotNext(1))
  assert records(database, record) == 0
}

/// The record is written, its version waits, and the caller dies.
pub fn a_crash_between_two_writes_leaves_nothing_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  let locked: Subject(Subject(Nil)) = process.new_subject()
  process.spawn(fn() {
    pog.transaction(database, fn(transaction) {
      let assert Ok(_) = sql.hold_versions(transaction)
      let release: Subject(Nil) = process.new_subject()
      process.send(locked, release)
      let assert Ok(Nil) = process.receive(release, within: 5000)
      Ok(Nil)
    })
  })
  let assert Ok(release) = process.receive(locked, within: 5000)
  let answer = process.new_subject()
  let caller =
    process.spawn_unlinked(fn() {
      process.send(answer, database.start(store, record, 1, "a"))
    })
  // It has not answered: it waits for the second write.
  assert process.receive(answer, within: 500) == Error(Nil)
  process.kill(caller)
  process.sleep(100)
  process.send(release, Nil)
  assert records(database, record) == 0
  assert database.start(store, record, 1, "b") == Ok(registry.Done)
}
