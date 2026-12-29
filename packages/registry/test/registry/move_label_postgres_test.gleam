//// The move slice on a real PostgreSQL. `DATABASE_URL` must point at a
//// disposable database with every migration applied.

import gleam/list
import pog
import registry
import registry/database
import registry/database/sql

const production = registry.Labelled("production")

pub fn a_rollback_is_one_more_move_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  database.publish(store, record, 1, "a")
  database.publish(store, record, 2, "b")
  assert database.text(store, record, production) == Error(registry.NotFound)
  assert database.move(store, record, 1, 0, "ann") == Ok(registry.Done)
  assert database.move(store, record, 2, 1, "ann") == Ok(registry.Done)
  assert database.text(store, record, production) == Ok("b")
  assert database.move(store, record, 1, 2, "bob") == Ok(registry.Done)
  assert database.text(store, record, production) == Ok("a")
  assert database.moves(store, record)
    == [#(1, "ann"), #(2, "ann"), #(1, "bob")]
}

pub fn of_two_people_at_once_one_moves_the_label_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  database.publish(store, record, 1, "a")
  database.publish(store, record, 2, "b")
  database.publish(store, record, 3, "c")
  let assert Ok(_) = database.move(store, record, 1, 0, "ann")
  let answers =
    database.at_once([
      fn() { database.move(store, record, 2, 1, "ann") },
      fn() { database.move(store, record, 3, 1, "bob") },
    ])
  let last = case answers {
    [Ok(registry.Done), Error(registry.LabelMoved)] -> #(2, "ann")
    [Error(registry.LabelMoved), Ok(registry.Done)] -> #(3, "bob")
    _ -> #(0, "")
  }
  assert database.moves(store, record) == [#(1, "ann"), last]
}

pub fn a_repeated_move_is_recorded_once_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  database.publish(store, record, 1, "a")
  let answers =
    database.at_once(list.repeat(
      fn() { database.move(store, record, 1, 0, "ann") },
      10,
    ))
  assert list.count(answers, fn(answer) { answer == Ok(registry.Done) }) == 1
  assert list.count(answers, fn(answer) { answer == Ok(registry.Repeated) })
    == 9
  assert database.moves(store, record) == [#(1, "ann")]
}

pub fn a_label_never_points_past_the_review_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  let assert Ok(_) = database.start(store, record, 1, "a")
  assert database.move(store, record, 1, 0, "ann")
    == Error(registry.WrongState(registry.Draft))
  let assert Error(pog.PostgresqlError(..)) =
    sql.insert_move(database, record.scope, 1)
  assert database.moves(store, record) == []
}

pub fn the_record_of_moves_is_append_only_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  database.publish(store, record, 1, "a")
  let assert Ok(_) = database.move(store, record, 1, 0, "ann")
  let assert Error(pog.PostgresqlError(..)) =
    sql.change_move(database, record.scope)
  let assert Error(pog.PostgresqlError(..)) = sql.truncate_moves(database)
  assert database.moves(store, record) == [#(1, "ann")]
}
