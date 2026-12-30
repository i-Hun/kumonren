//// Reads by number and by label return complete version metadata.

import gleam/list
import registry
import registry/database

fn read(
  store: registry.Store,
  record: registry.Record,
  selector: registry.Selector,
) -> Result(#(registry.Version, String), registry.Refusal) {
  registry.read_version(store, scopes: [record.scope], record:, selector:)
}

pub fn a_version_comes_with_its_text_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  database.publish(store, record, 1, "a")
  database.publish(store, record, 2, "b")
  database.publish(store, record, 3, "text")
  let assert Ok(registry.Done) = database.move(store, record, 3, 0, "ann")
  let assert Ok(registry.Done) = database.start(store, record, 4, "d")
  let assert [_, _, stored, _] = database.history(store, record).versions
  use selector <- list.each([
    registry.Numbered(3),
    registry.Labelled("production"),
  ])
  assert read(store, record, selector)
    == Ok(#(
      registry.Version(
        number: 3,
        state: registry.Published,
        sha256: database.digest("text"),
        author: "ann",
        changed_by: "bob",
        changed_at: stored.changed_at,
      ),
      "text",
    ))
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  let store = database.unstarted_store()
  let record = database.fresh()
  assert read(store, record, registry.Numbered(0))
    == Error(registry.Invalid("version"))
  assert read(store, record, registry.Labelled(""))
    == Error(registry.Invalid("label"))
}
