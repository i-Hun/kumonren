//// The list slice on a real PostgreSQL. `DATABASE_URL` must point at a
//// disposable database with every migration applied.

import gleam/list
import registry
import registry/database

fn labelled(
  store: registry.Store,
  scopes: List(String),
  singles: List(registry.Record),
) -> List(#(registry.Record, Int)) {
  let assert Ok(found) =
    registry.list_labelled(
      store,
      scopes:,
      kind: registry.Skill,
      singles: list.map(singles, fn(record) { #(record.scope, record.name) }),
      label: "production",
    )
  list.map(found, fn(listed) { #(listed.0, { listed.1 }.number) })
}

pub fn the_list_follows_the_label_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  database.publish(store, record, 1, "a")
  assert labelled(store, [record.scope], []) == []
  let assert Ok(_) = database.move(store, record, 1, 0, "ann")
  database.publish(store, record, 2, "b")
  assert labelled(store, [record.scope], []) == [#(record, 1)]
  let assert Ok(_) = database.move(store, record, 2, 1, "ann")
  let assert Ok(_) = database.start(store, record, 3, "c")
  assert labelled(store, [record.scope], []) == [#(record, 2)]
  let assert Ok(_) = database.move(store, record, 1, 2, "ann")
  assert labelled(store, [record.scope], []) == [#(record, 1)]
}

pub fn only_whole_scopes_and_single_records_are_listed_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let own = database.fresh()
  let single = database.fresh()
  let records = [
    own,
    registry.Record(..own, name: "year-report"),
    registry.Record(..own, kind: registry.McpServer),
    single,
    registry.Record(..single, name: "year-report"),
    database.fresh(),
  ]
  list.each(records, fn(record) {
    database.publish(store, record, 1, "a")
    let assert Ok(_) = database.move(store, record, 1, 0, "ann")
  })
  assert labelled(store, [own.scope], [])
    == [#(own, 1), #(registry.Record(..own, name: "year-report"), 1)]
  assert labelled(store, [], [single]) == [#(single, 1)]
  assert labelled(store, [own.scope], [own, single]) |> list.length == 3
  // A pair names one record: the scope of one and the name of another do not.
  assert labelled(store, [], [
      registry.Record(..own, scope: "team/none"),
      single,
    ])
    == [#(single, 1)]
  assert labelled(store, [], []) == []
}
