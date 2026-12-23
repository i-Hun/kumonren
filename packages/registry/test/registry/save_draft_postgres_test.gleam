//// The save slice on a real PostgreSQL. `DATABASE_URL` must point at a
//// disposable database with every migration applied.

import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/option.{type Option, Some}
import pog
import registry
import registry/db.{
  at_once, digest, fresh, history, publish, start, states, step, text, with_db,
}
import registry/db/sql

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

fn records(db: pog.Connection, record: registry.Record) -> Int {
  let assert Ok(pog.Returned(rows: [row], ..)) =
    sql.count_resources(db, record.scope)
  row.found
}

pub fn equal_first_drafts_at_once_are_one_version_test() {
  use db <- with_db
  let store = registry.postgres(db)
  let record = fresh()
  let answers = at_once(list.repeat(fn() { start(store, record, 1, "a") }, 20))
  assert list.count(answers, fn(answer) { answer == Ok(registry.Done) }) == 1
  assert list.count(answers, fn(answer) { answer == Ok(registry.Repeated) })
    == 19
  assert states(store, record) == [#(1, registry.Draft)]
}

pub fn a_second_draft_at_the_same_moment_is_refused_test() {
  use db <- with_db
  let store = registry.postgres(db)
  let record = fresh()
  publish(store, record, 1, "a")
  let answers =
    at_once([
      fn() { start(store, record, 2, "b") },
      fn() { start(store, record, 2, "c") },
    ])
  assert list.contains(answers, Ok(registry.Done))
  assert list.contains(answers, Error(registry.DraftExists(2)))
  assert start(store, record, 3, "d") == Error(registry.DraftExists(2))
  assert states(store, record)
    == [#(1, registry.Published), #(2, registry.Draft)]
}

pub fn two_people_do_not_overwrite_each_other_test() {
  use db <- with_db
  let store = registry.postgres(db)
  let record = fresh()
  let assert Ok(registry.Done) = start(store, record, 1, "a")
  let seen = Some(digest("a"))
  let answers =
    at_once([
      fn() { change(store, record, "b", seen, "ann") },
      fn() { change(store, record, "c", seen, "bob") },
    ])
  let #(body, author) = case answers {
    [Ok(registry.Done), Error(registry.TextChanged)] -> #("b", "ann")
    [Error(registry.TextChanged), Ok(registry.Done)] -> #("c", "bob")
    _ -> #("", "")
  }
  assert text(store, record, registry.Numbered(1)) == Ok(body)
  let assert [version] = history(store, record).versions
  assert #(version.author, version.changed_by, version.sha256)
    == #(author, author, digest(body))
}

pub fn a_published_version_never_changes_test() {
  use db <- with_db
  let store = registry.postgres(db)
  let record = fresh()
  publish(store, record, 1, "a")
  assert change(store, record, "b", Some(digest("a")), "ann")
    == Error(registry.WrongState(registry.Published))
  // Nor past the rules of the module.
  let assert Error(pog.PostgresqlError(..)) =
    sql.change_body(db, record.scope, "b")
  let assert Error(pog.PostgresqlError(..)) =
    sql.force_state(db, record.scope, 1, "draft")
  let assert Error(pog.PostgresqlError(..)) =
    sql.delete_version(db, record.scope)
  assert text(store, record, registry.Numbered(1)) == Ok("a")
}

pub fn a_version_in_review_keeps_its_text_test() {
  use db <- with_db
  let store = registry.postgres(db)
  let record = fresh()
  let assert Ok(_) = start(store, record, 1, "a")
  let assert Ok(_) = step(store, record, 1, "a", registry.Submit)
  assert change(store, record, "b", Some(digest("a")), "ann")
    == Error(registry.WrongState(registry.InReview))
  let assert Error(pog.PostgresqlError(..)) =
    sql.change_body(db, record.scope, "b")
  assert text(store, record, registry.Numbered(1)) == Ok("a")
}

pub fn the_database_keeps_one_draft_and_true_digests_test() {
  use db <- with_db
  let store = registry.postgres(db)
  let record = fresh()
  let assert Ok(_) = start(store, record, 1, "a")
  let assert Error(pog.ConstraintViolated(constraint: "version_one_draft", ..)) =
    sql.insert_version(db, record.scope, 2, "draft")
  let assert Error(pog.ConstraintViolated(
    constraint: "version_digest_matches_body",
    ..,
  )) = sql.change_digest(db, record.scope)
  Nil
}

pub fn a_refused_first_draft_leaves_no_record_test() {
  use db <- with_db
  let store = registry.postgres(db)
  let record = fresh()
  assert start(store, record, 2, "a") == Error(registry.VersionNotNext(1))
  assert records(db, record) == 0
}

/// The record is written, its version waits, and the caller dies.
pub fn a_crash_between_two_writes_leaves_nothing_test() {
  use db <- with_db
  let store = registry.postgres(db)
  let record = fresh()
  let locked: Subject(Subject(Nil)) = process.new_subject()
  process.spawn(fn() {
    pog.transaction(db, fn(tx) {
      let assert Ok(_) = sql.hold_versions(tx)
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
      process.send(answer, start(store, record, 1, "a"))
    })
  // It has not answered: it waits for the second write.
  assert process.receive(answer, within: 500) == Error(Nil)
  process.kill(caller)
  process.sleep(100)
  process.send(release, Nil)
  assert records(db, record) == 0
  assert start(store, record, 1, "b") == Ok(registry.Done)
}
