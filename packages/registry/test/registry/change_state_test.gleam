//// Input checks for changing the state of a version.

import registry
import registry/database

fn change(
  store: registry.Store,
  record: registry.Record,
  version: Int,
  sha256: String,
  step: registry.Step,
  person: String,
) -> Result(registry.Outcome, registry.Refusal) {
  registry.change_state(
    store,
    scopes: [record.scope],
    record:,
    version:,
    sha256:,
    step:,
    person:,
  )
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  let store = database.unstarted_store()
  let record = database.fresh()
  assert change(store, record, 0, "abc", registry.Submit, "ann")
    == Error(registry.Invalid("version"))
  assert change(store, record, 1, "", registry.Submit, "ann")
    == Error(registry.Invalid("sha256"))
  assert change(store, record, 1, "abc", registry.Submit, "")
    == Error(registry.Invalid("person"))
}
