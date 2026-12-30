//// Input checks for moving a label.

import registry
import registry/database

fn move(
  store: registry.Store,
  record: registry.Record,
  label: String,
  version: Int,
  seen: Int,
  person: String,
) -> Result(registry.Outcome, registry.Refusal) {
  registry.move_label(
    store,
    scopes: [record.scope],
    record:,
    label:,
    version:,
    seen:,
    person:,
  )
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  let store = database.unstarted_store()
  let record = database.fresh()
  assert move(store, record, "", 1, 0, "ann")
    == Error(registry.Invalid("label"))
  assert move(store, record, "p", 0, 0, "ann")
    == Error(registry.Invalid("version"))
  assert move(store, record, "p", 1, -1, "ann")
    == Error(registry.Invalid("seen"))
  assert move(store, record, "p", 1, 0, "") == Error(registry.Invalid("person"))
}
