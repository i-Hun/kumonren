//// The module through its public file on a real PostgreSQL. `DATABASE_URL`
//// must point at a disposable database with every migration applied.

import envoy
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import images.{Image, Kept}
import images/sql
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

pub fn an_image_comes_back_byte_for_byte_and_is_kept_once_test() -> Nil {
  use db <- with_db
  let turn_id = fresh_turn()
  let content = gif(1)
  let assert Ok(Kept(sha256:, media_type: "image/gif") as kept) =
    images.keep(db, turn_id:, content:)
  assert images.keep(db, turn_id:, content:) == Ok(kept)
  assert images.find(db, turn_id:, sha256:)
    == Ok(Some(Image("image/gif", content)))
}

pub fn an_image_of_another_turn_is_unknown_test() -> Nil {
  use db <- with_db
  let assert Ok(Kept(sha256:, ..)) =
    images.keep(db, turn_id: fresh_turn(), content: gif(1))
  assert images.find(db, turn_id: fresh_turn(), sha256:) == Ok(None)
}

pub fn a_turn_keeps_a_limited_number_test() -> Nil {
  use db <- with_db
  let turn_id = fresh_turn()
  list.repeat(Nil, images.turn_limit)
  |> list.index_map(fn(_, index) {
    let assert Ok(_) = images.keep(db, turn_id:, content: gif(index))
  })
  assert images.keep(db, turn_id:, content: gif(-1)) == Error(images.TooMany)
  let assert Ok(_) = images.keep(db, turn_id:, content: gif(0))
  let assert Ok(_) = images.keep(db, turn_id: fresh_turn(), content: gif(-1))
  Nil
}

pub fn a_kept_image_never_changes_test() -> Nil {
  use db <- with_db
  let turn_id = fresh_turn()
  let assert Ok(_) = images.keep(db, turn_id:, content: gif(1))
  let assert Error(_) = sql.change_image(db, turn_id)
  let assert Error(_) = sql.delete_image(db, turn_id)
  Nil
}
