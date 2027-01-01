import gleam/list
import pog
import registry
import registry/database

/// Version, and text, of what the batch finds under `production`.
fn read(
  connection: pog.Connection,
  records: List(registry.Record),
) -> List(#(registry.Record, Int, String)) {
  let assert Ok(found) =
    registry.read_labelled_many(
      registry.postgres(connection),
      scopes: list.map(records, fn(record) { record.scope }),
      kind: registry.Skill,
      records: list.map(records, fn(record) { #(record.scope, record.name) }),
      label: "production",
    )
  list.map(found, fn(one) { #(one.0, { one.1 }.number, one.2) })
}

fn label(
  store: registry.Store,
  record: registry.Record,
  name: String,
  version: Int,
  seen: Int,
) -> Nil {
  let assert Ok(registry.Done) =
    registry.move_label(
      store,
      scopes: [record.scope],
      record:,
      label: name,
      version:,
      seen:,
      person: "ann",
    )
  Nil
}

pub fn the_latest_move_of_the_label_holds_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  database.publish(store, record, 1, "first")
  database.publish(store, record, 2, "second")
  label(store, record, "production", 1, 0)
  label(store, record, "production", 2, 1)
  assert read(database, [record]) == [#(record, 2, "second")]
}

pub fn a_record_of_another_kind_is_not_read_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let skill = database.fresh()
  let server = registry.Record(..skill, kind: registry.McpServer)
  database.publish(store, skill, 1, "skill")
  database.publish(store, server, 1, "server")
  label(store, skill, "production", 1, 0)
  label(store, server, "production", 1, 0)
  assert read(database, [skill]) == [#(skill, 1, "skill")]
}

pub fn moves_of_another_label_do_not_count_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  let elsewhere = database.fresh()
  database.publish(store, record, 1, "first")
  database.publish(store, record, 2, "second")
  database.publish(store, elsewhere, 1, "staged")
  label(store, record, "production", 1, 0)
  // The later moves, so they would win if the label were not asked for.
  label(store, record, "staging", 1, 0)
  label(store, record, "staging", 2, 1)
  label(store, elsewhere, "staging", 1, 0)
  assert read(database, [record, elsewhere]) == [#(record, 1, "first")]
}

pub fn a_name_that_no_record_can_have_is_left_out_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  database.publish(store, record, 1, "first")
  label(store, record, "production", 1, 0)
  let broken = registry.Record(..record, name: "a\u{0000}b")
  let nowhere = registry.Record(..record, scope: "a\u{0000}b")
  let assert Ok([#(found, _, "first")]) =
    registry.read_labelled_many(
      store,
      scopes: [record.scope],
      kind: registry.Skill,
      records: list.map([broken, record, nowhere], fn(one) {
        #(one.scope, one.name)
      }),
      label: "production",
    )
  assert found == record
}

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
