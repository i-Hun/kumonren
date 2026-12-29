//// The module through its public file on a real PostgreSQL. `DATABASE_URL`
//// must point at a disposable database with every migration applied.

import envoy
import files.{type File}
import files/domain
import files/keep_file/handler
import files/keep_file/postgres
import files/ports
import files/sql
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import objects.{type Bucket}
import pog
import storage

fn with_db(run: fn(pog.Connection, Bucket) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("test_pool"), url, 4)
  let assert Ok(started) = pog.start(config)
  run(started.data, objects.in_memory())
  process.send_exit(started.pid)
}

fn fresh(prefix: String) -> String {
  prefix <> int.to_string(int.random(1_000_000_000))
}

/// Every byte value, so that nothing on the way reads the bytes as text.
fn bytes(number: Int) -> BitArray {
  list.repeat(Nil, 256)
  |> list.index_fold(<<number:32>>, fn(bytes, _, index) {
    <<bytes:bits, index>>
  })
}

fn attach(
  database: pog.Connection,
  bucket: Bucket,
  session_id: String,
  content: BitArray,
) -> Result(File, files.Refusal) {
  files.attach(
    database,
    bucket,
    session_id:,
    person_id: session_id,
    name: "a.bin",
    content:,
  )
}

fn give(
  database: pog.Connection,
  bucket: Bucket,
  session_id: String,
  person person_id: String,
  name name: String,
) -> Result(File, files.Refusal) {
  files.upload(
    database,
    bucket,
    session_id:,
    person_id:,
    turn_id: Some("t-1"),
    name:,
    content: bytes(1),
    limit: files.limited,
  )
  |> result.try(files.keep(database, _))
}

pub fn a_file_comes_back_byte_for_byte_and_is_kept_once_test() -> Nil {
  use database, bucket <- with_db
  let session = fresh("s-")
  let assert Ok(file) = attach(database, bucket, session, bytes(1))
  assert attach(database, bucket, session, bytes(1)) == Ok(file)
  assert files.list(database, session_id: session) == Ok([file])
  assert file.bytes == 260
  let assert Ok(Some(whole)) =
    files.read(database, bucket, session_id: session, file_id: file.id)
  assert whole.name == file.name
  assert whole.content == bytes(1)
}

pub fn a_file_of_another_conversation_is_unknown_test() -> Nil {
  use database, bucket <- with_db
  let assert Ok(file) = attach(database, bucket, fresh("s-"), bytes(1))
  let other = fresh("s-")
  assert files.read(database, bucket, session_id: other, file_id: file.id)
    == Ok(None)
  assert files.remove(database, session_id: other, file_id: file.id)
    == Ok(False)
  assert files.list(database, session_id: other) == Ok([])
}

pub fn a_file_of_the_agent_names_its_turn_test() -> Nil {
  use database, bucket <- with_db
  let session = fresh("s-")
  let assert Ok(own) = attach(database, bucket, session, bytes(1))
  let assert Ok(given) =
    give(database, bucket, session, person: session, name: "out/a.bin")
  assert own.turn_id == None
  assert given.turn_id == Some("t-1")
  assert given.name == own.name
  assert files.list(database, session_id: session) == Ok([own, given])
}

pub fn a_removed_file_is_gone_and_may_come_again_test() -> Nil {
  use database, bucket <- with_db
  let session = fresh("s-")
  let assert Ok(file) = attach(database, bucket, session, bytes(1))
  assert files.remove(database, session_id: session, file_id: file.id)
    == Ok(True)
  assert files.remove(database, session_id: session, file_id: file.id)
    == Ok(False)
  assert files.list(database, session_id: session) == Ok([])
  assert attach(database, bucket, session, bytes(1)) == Ok(file)
}

pub fn a_kept_file_never_changes_test() -> Nil {
  use database, bucket <- with_db
  let session = fresh("s-")
  let assert Ok(_) = attach(database, bucket, session, bytes(1))
  let assert Error(_) = sql.rename_file(database, session)
  Nil
}

/// Whatever conversation a file is in, and whoever made it.
pub fn every_file_of_a_person_counts_test() -> Nil {
  use database, bucket <- with_db
  let person = fresh("p-")
  let first = fresh("s-")
  let assert Ok(_) =
    files.attach(
      database,
      bucket,
      session_id: first,
      person_id: person,
      name: "a",
      content: bytes(1),
    )
  let assert Ok(_) = give(database, bucket, fresh("s-"), person:, name: "a")
  // Of another person, though in the same conversation.
  let assert Ok(_) = attach(database, bucket, first, bytes(2))
  let used = {
    use transaction <- storage.transaction(database, on_failure: fn(failure) {
      ports.StoreDefect(string.inspect(failure))
    })
    let assert Ok(store) = postgres.locked(transaction, person)
    store.used(person)
  }
  assert used == Ok(520)
}

/// Every stray is older than that.
const now = -60

/// The bucket holds the content of the files that are there, and nothing else.
pub fn content_goes_with_its_file_test() -> Nil {
  use database, bucket <- with_db
  let session = fresh("s-")
  let upload = fn(number) {
    files.upload(
      database,
      bucket,
      session_id: session,
      person_id: session,
      turn_id: None,
      name: "a",
      content: bytes(number),
      limit: files.limited,
    )
  }
  let assert Ok(before) = files.object_names(database)
  let assert Ok(kept) = upload(1)
  let assert Ok(late) = upload(1)
  let assert Ok(removed) = upload(2)
  let assert Ok(left) = upload(3)
  let assert Ok(file) = files.keep(database, kept)
  // The same file came twice at the same time: one of them stays.
  assert files.keep(database, late) == Ok(file)
  let assert Ok(first) = files.object_names(database)
  let assert Ok(second) = files.keep(database, removed)
  let assert Ok(both) = files.object_names(database)
  let assert [gone] =
    list.filter(both, fn(name) { !list.contains(first, name) })
  assert files.remove(database, session_id: session, file_id: second.id)
    == Ok(True)
  let assert Ok(names) = files.object_names(database)
  let assert [name] =
    list.filter(names, fn(name) { !list.contains(before, name) })
  let assert Ok(_) = objects.sweep(database, bucket, older_than_seconds: now)
  assert objects.read(bucket, name) == Ok(bytes(1))
  let assert Error(objects.Failed(_)) = objects.read(bucket, gone)
  assert files.keep(database, left) == Error(files.TryAgain)
}

/// Without the lock of the person several of them would see the last byte.
pub fn files_at_the_same_time_keep_the_limit_test() -> Nil {
  use database, bucket <- with_db
  let person = fresh("p-")
  let answers = process.new_subject()
  list.repeat(Nil, 8)
  |> list.index_map(fn(_, index) {
    process.spawn(fn() {
      process.send(answers, one_more(database, bucket, person, <<index>>))
    })
  })
  let got =
    list.repeat(Nil, 8)
    |> list.map(fn(_) {
      let assert Ok(answer) = process.receive(answers, within: 20_000)
      answer
    })
  assert list.count(got, result.is_ok) == 1
  assert list.count(got, fn(answer) { answer == Error(handler.NoRoom) }) == 7
}

/// One byte more for a person whose room has one byte left at first.
fn one_more(
  database: pog.Connection,
  bucket: Bucket,
  person: String,
  content: BitArray,
) -> Result(File, handler.Refusal) {
  let assert Ok(object) = objects.upload(database, bucket, content)
  let assert Ok(new) =
    domain.new_file(
      session_id: person,
      person_id: person,
      turn_id: None,
      name: "a",
      content:,
    )
  use transaction <- storage.transaction(database, on_failure: fn(failure) {
    handler.NotStored(ports.StoreDefect(string.inspect(failure)))
  })
  let assert Ok(store) = postgres.locked(transaction, person)
  let used = fn(person) {
    store.used(person) |> result.map(int.add(_, files.person_limit - 1))
  }
  handler.keep(ports.Store(..store, used:), handler.Limited, new, object)
}

pub fn a_name_reaches_the_table_as_it_was_cleaned_test() -> Nil {
  use database, bucket <- with_db
  let session = fresh("s-")
  let name = string.repeat("я", 300) <> ".csv"
  let content = <<1>>
  let assert Ok(file) =
    files.attach(
      database,
      bucket,
      session_id: session,
      person_id: session,
      name:,
      content:,
    )
  let assert Ok([listed]) = files.list(database, session_id: session)
  assert listed == file
}
