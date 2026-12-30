//// The module through its public file on a real PostgreSQL. `DATABASE_URL`
//// must point at a disposable database with every migration applied.

import envoy
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import images.{type Kept, type Refusal, Image, Kept}
import images/forget_turn/sql as forget_sql
import images/keep_image/sql as keep_sql
import images/sql
import objects.{type Bucket}
import pog
import storage

fn with_db(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("test_pool"), url, 2)
  let assert Ok(started) = pog.start(config)
  run(started.data)
  process.send_exit(started.pid)
}

fn fresh_turn() -> String {
  "turn-" <> int.to_string(int.random(1_000_000_000))
}

/// Every byte value, so that nothing on the way reads the bytes as text.
fn gif(number: Int) -> BitArray {
  let bytes =
    list.repeat(Nil, 256)
    |> list.index_fold(<<>>, fn(bytes, _, index) { <<bytes:bits, index>> })
  <<"GIF89a":utf8, number:32, bytes:bits>>
}

fn keep(
  database: pog.Connection,
  bucket: Bucket,
  turn_id: String,
  content: BitArray,
) -> Result(Kept, Refusal) {
  use uploaded <- result.try(images.upload(database, bucket, turn_id:, content:))
  images.keep(database, uploaded)
}

pub fn an_image_comes_back_byte_for_byte_and_is_kept_once_test() -> Nil {
  use database <- with_db
  let bucket = objects.in_memory()
  let turn_id = fresh_turn()
  let content = gif(1)
  let assert Ok(first) = images.upload(database, bucket, turn_id:, content:)
  let assert Ok(late) = images.upload(database, bucket, turn_id:, content:)
  let assert Ok(Kept(sha256:, media_type: "image/gif") as kept) =
    images.keep(database, first)
  assert images.keep(database, late) == Ok(kept)
  assert keep(database, bucket, turn_id, content) == Ok(kept)
  let assert Ok(page) = bucket.list("")
  let assert [_, _] = page.names
  assert images.find(database, bucket, turn_id:, sha256:)
    == Ok(Some(Image("image/gif", content)))
}

pub fn a_swept_upload_must_be_retried_test() -> Nil {
  use database <- with_db
  let bucket = objects.in_memory()
  let turn_id = fresh_turn()
  let assert Ok(uploaded) =
    images.upload(database, bucket, turn_id:, content: gif(1))
  let assert Ok(_) = objects.sweep(database, bucket, older_than_seconds: -60)
  assert images.keep(database, uploaded) == Error(images.TryAgain)
}

pub fn an_image_insert_constraint_is_named_and_rolls_back_the_keep_test() -> Nil {
  use database <- with_db
  let bucket = objects.in_memory()
  let turn_id = fresh_turn()
  let assert Ok(uploaded) =
    images.upload(database, bucket, turn_id:, content: gif(1))
  let assert Ok(page) = bucket.list("")
  let assert [object] = page.names
  let sha256 = string.repeat("0", 64)
  let other = fresh_turn()
  let assert Ok(_) =
    keep_sql.add_image(database, other, sha256, "image/gif", object)
  let kept = {
    use transaction <- storage.transaction(database, on_failure: fn(failure) {
      images.Failed(string.inspect(failure))
    })
    images.keep(transaction, uploaded)
  }
  assert kept == Error(images.Failed("constraint image_object_key"))
  let assert Ok(_) = forget_sql.delete_images(database, other)
  let assert Ok(Kept(sha256:, ..)) = images.keep(database, uploaded)
  assert images.find(database, bucket, turn_id:, sha256:)
    == Ok(Some(Image("image/gif", gif(1))))
}

pub fn an_image_of_another_turn_is_unknown_test() -> Nil {
  use database <- with_db
  let bucket = objects.in_memory()
  let assert Ok(Kept(sha256:, ..)) =
    keep(database, bucket, fresh_turn(), gif(1))
  assert images.find(database, bucket, turn_id: fresh_turn(), sha256:)
    == Ok(None)
}

pub fn a_turn_keeps_a_limited_number_test() -> Nil {
  use database <- with_db
  let bucket = objects.in_memory()
  let turn_id = fresh_turn()
  // The first look lets it pass, the turn is full before the second one.
  let assert Ok(late) =
    images.upload(database, bucket, turn_id:, content: gif(-1))
  list.repeat(Nil, images.turn_limit)
  |> list.index_map(fn(_, index) {
    let assert Ok(_) = keep(database, bucket, turn_id, gif(index))
  })
  assert images.keep(database, late) == Error(images.TooMany)
  assert keep(database, bucket, turn_id, gif(-1)) == Error(images.TooMany)
  let assert Ok(_) = keep(database, bucket, turn_id, gif(0))
  let assert Ok(_) = keep(database, bucket, fresh_turn(), gif(-1))
  Nil
}

pub fn a_kept_image_never_changes_test() -> Nil {
  use database <- with_db
  let turn_id = fresh_turn()
  let assert Ok(_) = keep(database, objects.in_memory(), turn_id, gif(1))
  let assert Error(_) = sql.change_image(database, turn_id)
  Nil
}

pub fn a_forgotten_turn_leaves_nothing_test() -> Nil {
  use database <- with_db
  let bucket = objects.in_memory()
  let turn_id = fresh_turn()
  let other = fresh_turn()
  let assert Ok(Kept(sha256:, ..)) = keep(database, bucket, turn_id, gif(1))
  let assert Ok(_) = keep(database, bucket, turn_id, gif(2))
  let assert Ok(_) = keep(database, bucket, other, gif(1))
  let assert Ok(turns) = images.turns(database)
  assert list.contains(turns, turn_id)
  let assert Ok(before) = bucket.list("")
  let assert Ok(kept) = images.object_names(database)
  assert list.all(before.names, list.contains(kept, _))

  assert images.forget(database, turn_id:) == Ok(2)
  assert images.forget(database, turn_id:) == Ok(0)
  assert images.find(database, bucket, turn_id:, sha256:) == Ok(None)
  let assert Ok(turns) = images.turns(database)
  assert !list.contains(turns, turn_id)
  // The bytes go too, and the other turn keeps its own.
  process.sleep(1100)
  let assert Ok(_) = objects.sweep(database, bucket, older_than_seconds: 1)
  let assert Ok(after) = bucket.list("")
  let assert [_] = after.names
  let assert Ok(Some(_)) =
    images.find(database, bucket, turn_id: other, sha256:)
  Nil
}
