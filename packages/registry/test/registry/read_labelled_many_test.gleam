import gleam/list
import registry
import registry/database

pub fn the_batch_reads_what_the_single_read_would_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let moved = database.fresh()
  let unlabelled = database.fresh()
  let foreign = database.fresh()
  database.publish(store, moved, 1, "first")
  database.publish(store, moved, 2, "second")
  database.publish(store, unlabelled, 1, "hidden")
  database.publish(store, foreign, 1, "foreign")
  let assert Ok(_) = database.move(store, moved, 1, 0, "ann")
  let assert Ok(_) = database.move(store, foreign, 1, 0, "ann")
  let assert Ok(found) =
    registry.read_labelled_many(
      store,
      scopes: [moved.scope, unlabelled.scope],
      kind: registry.Skill,
      records: list.map([moved, unlabelled, foreign], fn(record) {
        #(record.scope, record.name)
      }),
      label: "production",
    )
  let assert [#(record, version, "first")] = found
  assert record == moved
  assert version.number == 1
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  let read = fn(scopes, label) {
    registry.read_labelled_many(
      database.unstarted_store(),
      scopes:,
      kind: registry.Skill,
      records: [],
      label:,
    )
  }
  assert read(["a b"], "production") == Error(registry.Invalid("scopes"))
  assert read([], "") == Error(registry.Invalid("label"))
}
