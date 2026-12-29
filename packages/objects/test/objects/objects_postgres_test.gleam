//// The way of an object on a real PostgreSQL. `DATABASE_URL` must point at a
//// disposable database with every migration applied.

import envoy
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import objects
import objects/ports.{Bucket}
import objects/replacing
import pog
import storage

/// Every stray is older than that.
const now = -60

const day = 86_400

fn with_db(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("test_pool"), url, 4)
  let assert Ok(started) = pog.start(config)
  run(started.data)
  process.send_exit(started.pid)
}

fn fresh() -> BitArray {
  <<"content ":utf8, int.to_string(int.random(1_000_000_000)):utf8>>
}

fn uploaded(
  database: pog.Connection,
  bucket: objects.Bucket,
) -> #(String, BitArray) {
  let content = fresh()
  let assert Ok(name) = objects.upload(database, bucket, content)
  #(name, content)
}

pub fn a_kept_object_stays_test() -> Nil {
  use database <- with_db
  let bucket = objects.in_memory()
  let #(name, content) = uploaded(database, bucket)
  assert objects.keep(database, name) == Ok(Nil)
  let assert Ok(_) = objects.sweep(database, bucket, older_than_seconds: now)
  assert objects.read(bucket, name) == Ok(content)
}

pub fn the_same_content_makes_two_objects_test() -> Nil {
  use database <- with_db
  let bucket = objects.in_memory()
  let content = fresh()
  let assert Ok(first) = objects.upload(database, bucket, content)
  let assert Ok(second) = objects.upload(database, bucket, content)
  assert first != second
  assert objects.keep(database, first) == Ok(Nil)
  let assert Ok(_) = objects.sweep(database, bucket, older_than_seconds: now)
  assert objects.read(bucket, first) == Ok(content)
  assert bucket.get(second) == Ok(None)
}

/// A crash after the upload, or a record that was refused.
pub fn an_object_without_a_record_goes_after_its_time_test() -> Nil {
  use database <- with_db
  let bucket = objects.in_memory()
  let #(name, content) = uploaded(database, bucket)
  let assert Ok(_) = objects.sweep(database, bucket, older_than_seconds: day)
  assert bucket.get(name) == Ok(Some(content))
  let assert Ok(_) = objects.sweep(database, bucket, older_than_seconds: now)
  assert bucket.get(name) == Ok(None)
  // Its record would name nothing.
  assert objects.keep(database, name) == Error(objects.TryAgain)
}

pub fn an_upload_without_an_answer_leaves_a_note_test() -> Nil {
  use database <- with_db
  let bucket = objects.in_memory()
  let names = process.new_subject()
  let lossy =
    Bucket(..bucket, put: fn(name, content) {
      let assert Ok(Nil) = bucket.put(name, content)
      process.send(names, name)
      Error(ports.Unavailable)
    })
  assert objects.upload(database, lossy, fresh()) == Error(objects.TryAgain)
  let assert Ok(name) = process.receive(names, 0)
  let assert Ok(_) = objects.sweep(database, bucket, older_than_seconds: now)
  assert bucket.get(name) == Ok(None)
}

pub fn a_dropped_object_is_named_until_it_is_gone_test() -> Nil {
  use database <- with_db
  let bucket = objects.in_memory()
  let #(name, content) = uploaded(database, bucket)
  let is_named = fn() {
    objects.dropped(database) |> result.map(list.contains(_, name))
  }
  assert objects.keep(database, name) == Ok(Nil)
  assert is_named() == Ok(False)
  assert objects.drop(database, name) == Ok(Nil)
  assert is_named() == Ok(True)
  let assert Ok(_) = objects.sweep(database, bucket, older_than_seconds: day)
  assert objects.read(bucket, name) == Ok(content)
  let assert Ok(_) = objects.sweep(database, bucket, older_than_seconds: now)
  assert is_named() == Ok(False)
  assert bucket.get(name) == Ok(None)
}

/// The next pass ends what this one could not.
pub fn a_pass_that_broke_off_is_finished_later_test() -> Nil {
  use database <- with_db
  let bucket = objects.in_memory()
  let #(name, _) = uploaded(database, bucket)
  let broken = Bucket(..bucket, delete: fn(_) { Error(ports.Unavailable) })
  assert objects.sweep(database, broken, older_than_seconds: now)
    == Error(objects.TryAgain)
  assert objects.keep(database, name) == Error(objects.TryAgain)
  let assert Ok(_) = objects.sweep(database, bucket, older_than_seconds: day)
  assert bucket.get(name) == Ok(None)
}

pub fn an_object_with_other_bytes_is_not_given_test() -> Nil {
  use database <- with_db
  let bucket = objects.in_memory()
  let #(name, _) = uploaded(database, bucket)
  assert bucket.put(name, <<"other":utf8>>) == Ok(Nil)
  let assert Error(objects.Failed(_)) = objects.read(bucket, name)
  let assert Error(objects.Failed(_)) = objects.read(bucket, "none")
  Nil
}

/// A probe object went through one address and is seen through the other.
pub fn two_addresses_of_one_bucket_are_told_test() -> Nil {
  use database <- with_db
  let one = objects.in_memory()
  assert objects.is_its_earlier(database, one) == Ok(False)
  assert objects.is_its_earlier(database, replacing.bucket(one, one))
    == Ok(True)
  let other = objects.in_memory()
  assert objects.is_its_earlier(database, replacing.bucket(other, one))
    == Ok(False)
}

/// A backup from before the removal still names it.
pub fn a_dropped_object_is_copied_too_test() -> Nil {
  use database <- with_db
  let earlier = objects.in_memory()
  let current = objects.in_memory()
  let assert Ok(name) = objects.upload(database, earlier, <<"dropped":utf8>>)
  let bucket = replacing.bucket(current, earlier)
  // An upload that nobody kept yet is left alone.
  assert objects.copy_rest(database, bucket) == Ok(0)
  assert objects.keep(database, name) == Ok(Nil)
  assert objects.drop(database, name) == Ok(Nil)
  assert objects.copy_rest(database, bucket) == Ok(1)
  assert objects.missing(current, [name]) == Ok([])
}
