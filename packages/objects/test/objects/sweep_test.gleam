//// What a pass over the strays does, with fakes.

import gleam/erlang/process
import gleam/result
import objects/memory
import objects/ports.{Bucket, Strays}
import objects/sweep/handler

fn received(subject: process.Subject(String)) -> List(String) {
  case process.receive(subject, 0) {
    Ok(name) -> [name, ..received(subject)]
    Error(Nil) -> []
  }
}

/// One bad object must not keep the ones after it, and it stays a stray.
pub fn a_failure_is_told_and_holds_up_nothing_test() -> Nil {
  let forgotten = process.new_subject()
  let forget = fn(name) {
    process.send(forgotten, name)
    Ok(Nil)
  }
  // Two steps are due, then nothing.
  let due = process.new_subject()
  let strays =
    Strays(
      doom: fn() { process.receive(due, 0) |> result.unwrap([]) |> Ok },
      forget:,
    )
  process.send(due, ["a", "b", "c"])
  process.send(due, ["b"])
  let good = memory.bucket()
  let delete = fn(name) {
    case name {
      "b" -> Error(ports.Unavailable)
      _ -> Ok(Nil)
    }
  }
  assert handler.handle(strays, Bucket(..good, delete:))
    == Error(ports.Unavailable)
  assert received(forgotten) == ["a", "c"]
  process.send(due, ["b", "d"])
  process.send(due, ["e"])
  assert handler.handle(strays, good) == Ok(3)
}

pub fn without_the_database_nothing_is_deleted_test() -> Nil {
  let doom = fn() { Error(ports.Unavailable) }
  let strays = Strays(doom:, forget: fn(_) { panic as "forget" })
  let bucket = Bucket(..memory.bucket(), delete: fn(_) { panic as "delete" })
  assert handler.handle(strays, bucket) == Error(ports.Unavailable)
}
