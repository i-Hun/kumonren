//// Input checks for listing versions under a label.

import registry
import registry/database

fn labelled(
  store: registry.Store,
  scopes: List(String),
  singles: List(#(String, String)),
  label: String,
) -> Result(List(#(registry.Record, registry.Version)), registry.Refusal) {
  registry.list_labelled(store, scopes:, kind: registry.Skill, singles:, label:)
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  let store = database.unstarted_store()
  assert labelled(store, ["a b"], [], "p") == Error(registry.Invalid("scopes"))
  assert labelled(store, [], [#("", "a")], "p")
    == Error(registry.Invalid("scope"))
  assert labelled(store, [], [#("a", "")], "p")
    == Error(registry.Invalid("name"))
  assert labelled(store, [], [], "") == Error(registry.Invalid("label"))
}

pub fn the_labelled_version_keeps_its_digest_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  database.publish(store, record, 1, "a")
  database.publish(store, record, 2, "b")
  database.publish(store, record, 3, "text")
  let assert Ok(registry.Done) = database.move(store, record, 3, 0, "ann")
  let single = database.fresh()
  let assert Ok([#(found, version)]) =
    labelled(
      store,
      [record.scope],
      [#(single.scope, single.name)],
      "production",
    )
  assert found == record
  assert #(version.number, version.state, version.sha256)
    == #(3, registry.Published, database.digest("text"))
}
