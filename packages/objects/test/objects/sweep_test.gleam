//// What a pass over the strays does, through PostgreSQL.

import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import objects
import objects/database
import objects/ports.{Bucket}
import pog

fn uploaded(
  database: pog.Connection,
  bucket: objects.Bucket,
  content: BitArray,
) -> String {
  let assert Ok(name) = objects.upload(database, bucket, content)
  name
}

/// One bad object must not keep the others, and it stays a stray.
pub fn a_failure_is_told_and_holds_up_nothing_test() -> Nil {
  use database <- database.with_db
  let bucket = objects.in_memory()
  let names = list.map([1, 1, 1], fn(_) { uploaded(database, bucket, <<1>>) })
  let failures = process.new_subject()
  let broken =
    Bucket(..bucket, delete: fn(name) {
      case list.contains(names, name) {
        False -> bucket.delete(name)
        True -> {
          // Fail on the first fixture returned, and on any retry of it.
          let stuck = case process.receive(failures, 0) {
            Ok(stuck) -> stuck
            Error(Nil) -> name
          }
          process.send(failures, stuck)
          case name == stuck {
            True -> Error(ports.Unavailable)
            False -> bucket.delete(name)
          }
        }
      }
    })
  assert objects.sweep(database, broken, older_than_seconds: -60)
    == Error(objects.TryAgain)
  let assert Ok(stuck) = process.receive(failures, 0)
  assert bucket.get(stuck) == Ok(Some(<<1>>))
  assert objects.keep(database, stuck) == Error(objects.TryAgain)
  names
  |> list.filter(fn(name) { name != stuck })
  |> list.each(fn(name) {
    assert bucket.get(name) == Ok(None)
  })

  let next = uploaded(database, bucket, <<4>>)
  let end = uploaded(database, bucket, <<5>>)
  assert objects.sweep(database, bucket, older_than_seconds: -60) == Ok(3)
  list.each([stuck, next, end], fn(name) {
    assert bucket.get(name) == Ok(None)
  })
}

pub fn without_the_database_nothing_is_deleted_test() -> Nil {
  use database <- database.without_db
  let bucket = Bucket(..objects.in_memory(), delete: fn(_) { panic as "delete" })
  assert objects.sweep(database, bucket, older_than_seconds: -60)
    == Error(objects.TryAgain)
}
