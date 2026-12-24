//// One bucket takes the place of another, with buckets in the memory.

import gleam/list
import gleam/option.{None, Some}
import objects/domain
import objects/memory
import objects/moving
import objects/ports.{type Bucket, Bucket}

fn filled(bucket: Bucket, content: BitArray) -> String {
  let name = domain.name(content, <<0:128>>)
  assert bucket.put(name, content) == Ok(Nil)
  name
}

pub fn an_object_is_there_from_the_first_moment_test() -> Nil {
  let earlier = memory.bucket()
  let current = memory.bucket()
  let name = filled(earlier, <<1>>)
  let bucket = moving.bucket(current, earlier)
  assert bucket.get(name) == Ok(Some(<<1>>))
  // New ones go to the new bucket.
  let new = filled(bucket, <<2>>)
  assert current.get(new) == Ok(Some(<<2>>))
  assert earlier.get(new) == Ok(None)
}

pub fn everything_moves_and_nothing_is_left_test() -> Nil {
  let earlier = memory.bucket()
  let current = memory.bucket()
  let names =
    list.repeat(Nil, 25)
    |> list.index_map(fn(_, index) { filled(earlier, <<index>>) })
  // A server gives a page at a time.
  let paged =
    Bucket(..earlier, list: fn() {
      let assert Ok(names) = earlier.list()
      Ok(list.take(names, 10))
    })
  let bucket = moving.bucket(current, paged)
  assert bucket.tidy() == Ok(25)
  assert earlier.list() == Ok([])
  list.each(names, fn(name) {
    let assert Ok(Some(_)) = current.get(name)
  })
  assert bucket.tidy() == Ok(0)
}

/// Whatever fails, one of the buckets has it.
pub fn an_object_leaves_only_after_it_arrived_test() -> Nil {
  let earlier = memory.bucket()
  let name = filled(earlier, <<1>>)
  let full =
    Bucket(..memory.bucket(), put: fn(_, _) { Error(ports.Unavailable) })
  assert moving.bucket(full, earlier).tidy() == Error(ports.Unavailable)
  assert earlier.get(name) == Ok(Some(<<1>>))
}

pub fn a_bad_object_holds_up_nothing_test() -> Nil {
  let earlier = memory.bucket()
  let bad = domain.name(<<1>>, <<1:128>>)
  assert earlier.put(bad, <<2>>) == Ok(Nil)
  // Not ours, so not touched.
  assert earlier.put("notes.txt", <<3>>) == Ok(Nil)
  let good = list.map([4, 5, 6], fn(byte) { filled(earlier, <<byte>>) })
  let current = memory.bucket()
  let assert Error(ports.Defect(_)) = moving.bucket(current, earlier).tidy()
  list.each(good, fn(name) {
    let assert Ok(Some(_)) = current.get(name)
  })
  assert earlier.get(bad) == Ok(Some(<<2>>))
  assert earlier.get("notes.txt") == Ok(Some(<<3>>))
}

pub fn a_deleted_object_is_gone_from_both_test() -> Nil {
  let earlier = memory.bucket()
  let current = memory.bucket()
  let name = filled(earlier, <<1>>)
  assert current.put(name, <<1>>) == Ok(Nil)
  assert moving.bucket(current, earlier).delete(name) == Ok(Nil)
  assert earlier.get(name) == Ok(None)
  assert current.get(name) == Ok(None)
}

/// Between the two looks of a reader the object may move.
pub fn a_reader_finds_an_object_on_its_way_test() -> Nil {
  let earlier = memory.bucket()
  let current = memory.bucket()
  let name = filled(earlier, <<1>>)
  let bucket = moving.bucket(current, earlier)
  let slow =
    Bucket(..earlier, get: fn(name) {
      let assert Ok(1) = bucket.tidy()
      earlier.get(name)
    })
  assert moving.bucket(current, slow).get(name) == Ok(Some(<<1>>))
}
