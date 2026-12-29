import envoy
import erasure
import gleam/erlang/process
import gleam/list
import gleam/otp/actor
import gleeunit
import pog
import storage

pub fn main() -> Nil {
  gleeunit.main()
}

pub fn an_erasure_is_kept_with_its_disks_until_they_are_removed_test() -> Nil {
  let database = database()
  let subject = erasure.Person("erasure-test-person")
  let assert Ok(Nil) =
    erasure.record(database, subject, disks: ["erasure-test-a"])
  // A later erasure of the same subject adds its disks to the one row.
  let assert Ok(Nil) =
    erasure.record(database, subject, disks: ["erasure-test-b"])

  let assert Ok(all) = erasure.all(database)
  let assert [tombstone] = list.filter(all, fn(one) { one.subject == subject })
  let assert Ok(True) = erasure.is_applied(database, tombstone)
  let assert Ok(False) =
    erasure.is_applied(
      database,
      erasure.Tombstone(subject, tombstone.erased_at + 1),
    )

  let assert Ok(disks) = erasure.pending_disks(database)
  assert list.contains(disks, "erasure-test-a")
  assert list.contains(disks, "erasure-test-b")
  let assert Ok(Nil) = erasure.disk_removed(database, "erasure-test-a")
  let assert Ok(disks) = erasure.pending_disks(database)
  assert !list.contains(disks, "erasure-test-a")
  assert list.contains(disks, "erasure-test-b")
  let assert Ok(Nil) = erasure.disk_removed(database, "erasure-test-b")
  Nil
}

pub fn only_two_kinds_of_subject_are_known_test() -> Nil {
  assert erasure.subject("person", "a") == Ok(erasure.Person("a"))
  assert erasure.subject("conversation", "b") == Ok(erasure.Conversation("b"))
  assert erasure.subject("team", "c") == Error(erasure.UnknownKind("team"))
}

fn database() -> pog.Connection {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let name = process.new_name("erasure_test")
  let assert Ok(pool) = storage.pool(name, url, 2)
  let assert Ok(actor.Started(data: database, ..)) = pog.start(pool)
  database
}
