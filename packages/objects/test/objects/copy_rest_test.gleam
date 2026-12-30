//// One bucket takes the place of another. The buckets are in memory;
//// PostgreSQL records which objects are strays.

import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import objects
import objects/database
import objects/domain
import objects/memory
import objects/ports.{type Bucket, Bucket}
import objects/replacing
import pog

fn filled(bucket: Bucket, content: BitArray) -> String {
  let name = domain.name(content, <<0:128>>)
  assert bucket.put(name, content) == Ok(Nil)
  name
}

pub fn an_object_is_there_from_the_first_moment_test() -> Nil {
  let earlier = memory.bucket()
  let current = memory.bucket()
  let name = filled(earlier, <<1>>)
  let bucket = replacing.bucket(current, earlier)
  assert bucket.get(name) == Ok(Some(<<1>>))
  // New ones go to the new bucket.
  let new = filled(bucket, <<2>>)
  assert current.get(new) == Ok(Some(<<2>>))
  assert earlier.get(new) == Ok(None)
}

pub fn a_bucket_without_an_earlier_one_has_no_rest_test() -> Nil {
  let database = pog.named_connection(process.new_name("no_pool"))
  assert objects.copy_rest(database, memory.bucket()) == Ok(0)
}

/// Also what is behind the first page of a list.
pub fn everything_is_copied_once_test() -> Nil {
  use database <- database.with_db
  let earlier = memory.bucket()
  let current = memory.bucket()
  let names =
    list.repeat(Nil, 1500)
    |> list.index_map(fn(_, index) { filled(earlier, <<index:32>>) })
  let bucket = replacing.bucket(current, earlier)
  assert objects.copy_rest(database, bucket) == Ok(1500)
  list.each(names, fn(name) {
    let assert Ok(Some(_)) = current.get(name)
  })
  assert objects.copy_rest(database, bucket) == Ok(0)
}

/// `sweep` may delete it from both buckets while a copy is on its way, and
/// nobody would know the copy.
pub fn a_stray_is_not_copied_test() -> Nil {
  use database <- database.with_db
  let earlier = memory.bucket()
  let current = memory.bucket()
  let assert Ok(stray) = objects.upload(database, earlier, <<1>>)
  let kept = filled(earlier, <<2>>)
  let bucket = replacing.bucket(current, earlier)
  assert objects.copy_rest(database, bucket) == Ok(1)
  assert current.get(stray) == Ok(None)
  assert current.get(kept) == Ok(Some(<<2>>))
  assert objects.keep(database, stray) == Ok(Nil)
}

pub fn an_unknown_stray_status_prevents_copying_test() -> Nil {
  use database <- database.without_db
  let earlier = memory.bucket()
  let current = memory.bucket()
  let name = filled(earlier, <<1>>)
  assert objects.copy_rest(database, replacing.bucket(current, earlier))
    == Error(objects.TryAgain)
  assert current.get(name) == Ok(None)
}

/// One server may have two addresses, and the settings of two hubs may name the
/// same buckets the other way round.
pub fn no_order_of_buckets_loses_an_object_test() -> Nil {
  use database <- database.with_db
  let one = memory.bucket()
  let other = memory.bucket()
  let name = filled(one, <<1>>)
  assert objects.copy_rest(database, replacing.bucket(one, one)) == Ok(0)
  assert objects.copy_rest(database, replacing.bucket(other, one)) == Ok(1)
  assert objects.copy_rest(database, replacing.bucket(one, other)) == Ok(0)
  assert one.get(name) == Ok(Some(<<1>>))
  assert other.get(name) == Ok(Some(<<1>>))
}

pub fn a_bad_object_holds_up_nothing_test() -> Nil {
  use database <- database.with_db
  let earlier = memory.bucket()
  let current = memory.bucket()
  let bad = domain.name(<<1>>, <<1:128>>)
  assert earlier.put(bad, <<2>>) == Ok(Nil)
  // Not ours.
  assert earlier.put("notes.txt", <<3>>) == Ok(Nil)
  let good = list.map([4, 5, 6], fn(byte) { filled(earlier, <<byte>>) })
  let assert Error(objects.Failed(_)) =
    objects.copy_rest(database, replacing.bucket(current, earlier))
  list.each(good, fn(name) {
    let assert Ok(Some(_)) = current.get(name)
  })
  assert current.get(bad) == Ok(None)
  assert current.get("notes.txt") == Ok(None)
}

pub fn a_foreign_page_does_not_hide_the_objects_after_it_test() -> Nil {
  use database <- database.with_db
  let earlier = memory.bucket()
  let current = memory.bucket()
  list.repeat(Nil, 1000)
  |> list.index_map(fn(_, index) {
    assert earlier.put("!" <> int.to_string(index), <<1>>) == Ok(Nil)
  })
  let name = filled(earlier, <<2>>)
  assert objects.copy_rest(database, replacing.bucket(current, earlier))
    == Ok(1)
  assert current.get(name) == Ok(Some(<<2>>))
  assert current.get("!0") == Ok(None)
}

pub fn a_list_that_repeats_itself_ends_test() -> Nil {
  let database = pog.named_connection(process.new_name("no_pool"))
  let earlier = memory.bucket()
  let name = filled(earlier, <<1>>)
  let stuck =
    Bucket(..earlier, list: fn(cursor) {
      let next = case cursor {
        "one" -> "two"
        _ -> "one"
      }
      Ok(ports.Page([name], Some(next)))
    })
  let assert Error(objects.Failed(_)) =
    objects.copy_rest(database, replacing.bucket(memory.bucket(), stuck))
  Nil
}

pub fn a_deleted_object_is_gone_from_both_test() -> Nil {
  let earlier = memory.bucket()
  let current = memory.bucket()
  let name = filled(earlier, <<1>>)
  assert current.put(name, <<1>>) == Ok(Nil)
  assert replacing.bucket(current, earlier).delete(name) == Ok(Nil)
  assert earlier.get(name) == Ok(None)
  assert current.get(name) == Ok(None)
}

pub fn a_check_looks_at_the_earlier_bucket_too_test() -> Nil {
  let bad = fn(failure) {
    Bucket(..memory.bucket(), check: fn() { Error(failure) })
  }
  let refused = ports.Defect("no")
  assert replacing.bucket(memory.bucket(), memory.bucket()).check() == Ok(Nil)
  assert replacing.bucket(bad(refused), memory.bucket()).check()
    == Error(refused)
  assert replacing.bucket(memory.bucket(), bad(refused)).check()
    == Error(ports.Defect("the earlier one: no"))
  assert replacing.bucket(memory.bucket(), bad(ports.Unavailable)).check()
    == Error(ports.Unavailable)
}
