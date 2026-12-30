//// The public history includes the version and move metadata.

import gleam/order
import gleam/time/timestamp
import registry
import registry/database

pub fn versions_and_moves_reach_the_caller_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  database.publish(store, record, 1, "text")
  let assert Ok(registry.Done) = database.move(store, record, 1, 0, "ann")
  let assert registry.History(versions: [found], moves: [move]) =
    database.history(store, record)
  assert #(found.number, found.state, found.author, found.changed_by)
    == #(1, registry.Published, "ann", "bob")
  assert #(move.label, move.number, move.version, move.moved_by)
    == #("production", 1, 1, "ann")
  assert timestamp.compare(move.moved_at, found.changed_at) != order.Lt
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  assert registry.read_history(
      database.unstarted_store(),
      scopes: [],
      record: registry.Record(..database.fresh(), name: ""),
    )
    == Error(registry.Invalid("name"))
}
