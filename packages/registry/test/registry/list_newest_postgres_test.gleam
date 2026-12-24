//// Newest versions on a real PostgreSQL. `DATABASE_URL` must point at a
//// disposable database with every migration applied.

import gleam/list
import registry
import registry/db

fn newest(
  store: registry.Store,
  scopes: List(String),
) -> List(#(registry.Record, Int, registry.State)) {
  let assert Ok(found) =
    registry.list_newest(store, scopes:, kind: registry.Skill)
  list.map(found, fn(listed) {
    #(listed.0, { listed.1 }.number, { listed.1 }.state)
  })
}

pub fn a_draft_is_listed_before_any_label_test() -> Nil {
  use db <- db.with_db
  let store = registry.postgres(db)
  let record = db.fresh()
  let assert Ok(_) = db.start(store, record, 1, "a")
  assert newest(store, [record.scope]) == [#(record, 1, registry.Draft)]
}

pub fn only_the_newest_version_of_own_records_is_listed_test() -> Nil {
  use db <- db.with_db
  let store = registry.postgres(db)
  let own = db.fresh()
  let second = registry.Record(..own, name: "year-report")
  db.publish(store, own, 1, "a")
  let assert Ok(_) = db.start(store, own, 2, "b")
  db.publish(store, second, 1, "a")
  // Another kind and another scope.
  db.publish(store, registry.Record(..own, kind: registry.McpServer), 1, "a")
  db.publish(store, db.fresh(), 1, "a")
  assert newest(store, [own.scope])
    == [#(own, 2, registry.Draft), #(second, 1, registry.Published)]
  assert newest(store, []) == []
}
