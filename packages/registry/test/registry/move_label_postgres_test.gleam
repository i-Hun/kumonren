//// The move slice on a real PostgreSQL. `DATABASE_URL` must point at a
//// disposable database with every migration applied.

import gleam/list
import pog
import registry
import registry/db
import registry/db/sql

const production = registry.Labelled("production")

pub fn a_rollback_is_one_more_move_test() -> Nil {
  use db <- db.with_db
  let store = registry.postgres(db)
  let record = db.fresh()
  db.publish(store, record, 1, "a")
  db.publish(store, record, 2, "b")
  assert db.text(store, record, production) == Error(registry.NotFound)
  assert db.move(store, record, 1, 0, "ann") == Ok(registry.Done)
  assert db.move(store, record, 2, 1, "ann") == Ok(registry.Done)
  assert db.text(store, record, production) == Ok("b")
  assert db.move(store, record, 1, 2, "bob") == Ok(registry.Done)
  assert db.text(store, record, production) == Ok("a")
  assert db.moves(store, record) == [#(1, "ann"), #(2, "ann"), #(1, "bob")]
}

pub fn of_two_people_at_once_one_moves_the_label_test() -> Nil {
  use db <- db.with_db
  let store = registry.postgres(db)
  let record = db.fresh()
  db.publish(store, record, 1, "a")
  db.publish(store, record, 2, "b")
  db.publish(store, record, 3, "c")
  let assert Ok(_) = db.move(store, record, 1, 0, "ann")
  let answers =
    db.at_once([
      fn() { db.move(store, record, 2, 1, "ann") },
      fn() { db.move(store, record, 3, 1, "bob") },
    ])
  let last = case answers {
    [Ok(registry.Done), Error(registry.LabelMoved)] -> #(2, "ann")
    [Error(registry.LabelMoved), Ok(registry.Done)] -> #(3, "bob")
    _ -> #(0, "")
  }
  assert db.moves(store, record) == [#(1, "ann"), last]
}

pub fn a_repeated_move_is_recorded_once_test() -> Nil {
  use db <- db.with_db
  let store = registry.postgres(db)
  let record = db.fresh()
  db.publish(store, record, 1, "a")
  let answers =
    db.at_once(list.repeat(fn() { db.move(store, record, 1, 0, "ann") }, 10))
  assert list.count(answers, fn(answer) { answer == Ok(registry.Done) }) == 1
  assert list.count(answers, fn(answer) { answer == Ok(registry.Repeated) })
    == 9
  assert db.moves(store, record) == [#(1, "ann")]
}

pub fn a_label_never_points_past_the_review_test() -> Nil {
  use db <- db.with_db
  let store = registry.postgres(db)
  let record = db.fresh()
  let assert Ok(_) = db.start(store, record, 1, "a")
  assert db.move(store, record, 1, 0, "ann")
    == Error(registry.WrongState(registry.Draft))
  let assert Error(pog.PostgresqlError(..)) =
    sql.insert_move(db, record.scope, 1)
  assert db.moves(store, record) == []
}

pub fn the_record_of_moves_is_append_only_test() -> Nil {
  use db <- db.with_db
  let store = registry.postgres(db)
  let record = db.fresh()
  db.publish(store, record, 1, "a")
  let assert Ok(_) = db.move(store, record, 1, 0, "ann")
  let assert Error(pog.PostgresqlError(..)) = sql.change_move(db, record.scope)
  let assert Error(pog.PostgresqlError(..)) = sql.delete_move(db, record.scope)
  let assert Error(pog.PostgresqlError(..)) = sql.truncate_moves(db)
  assert db.moves(store, record) == [#(1, "ann")]
}
