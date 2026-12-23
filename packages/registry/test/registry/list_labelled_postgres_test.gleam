//// The list slice on a real PostgreSQL. `DATABASE_URL` must point at a
//// disposable database with every migration applied.

import gleam/list
import registry
import registry/db.{fresh, move, publish, start, with_db}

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

pub fn the_list_follows_the_label_test() {
  use db <- with_db
  let store = registry.postgres(db)
  let record = fresh()
  publish(store, record, 1, "a")
  assert labelled(store, [record.scope], []) == []
  let assert Ok(_) = move(store, record, 1, 0, "ann")
  publish(store, record, 2, "b")
  assert labelled(store, [record.scope], []) == [#(record, 1)]
  let assert Ok(_) = move(store, record, 2, 1, "ann")
  let assert Ok(_) = start(store, record, 3, "c")
  assert labelled(store, [record.scope], []) == [#(record, 2)]
  let assert Ok(_) = move(store, record, 1, 2, "ann")
  assert labelled(store, [record.scope], []) == [#(record, 1)]
}

pub fn only_whole_scopes_and_single_records_are_listed_test() {
  use db <- with_db
  let store = registry.postgres(db)
  let own = fresh()
  let single = fresh()
  let records = [
    own,
    registry.Record(..own, name: "year-report"),
    registry.Record(..own, kind: registry.McpServer),
    single,
    registry.Record(..single, name: "year-report"),
    fresh(),
  ]
  list.each(records, fn(record) {
    publish(store, record, 1, "a")
    let assert Ok(_) = move(store, record, 1, 0, "ann")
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
