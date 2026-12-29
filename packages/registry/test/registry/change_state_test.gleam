//// Behaviour of the change slice with a fake store.

import gleam/list
import registry
import registry/domain
import registry/fake
import registry/ports

fn change(
  store: registry.Store,
  version: Int,
  sha256: String,
  step: registry.Step,
  person: String,
) -> Result(registry.Outcome, registry.Refusal) {
  registry.change_state(
    store,
    scopes: fake.scopes,
    record: fake.record,
    version:,
    sha256:,
    step:,
    person:,
  )
}

pub fn a_checked_step_reaches_the_store_test() -> Nil {
  use #(step, expected) <- list.each([
    #(registry.Submit, domain.Submit),
    #(registry.Publish, domain.Publish),
    #(registry.Reject, domain.Reject),
  ])
  let store =
    ports.Store(..fake.unreachable(), change_state: fn(target, change) {
      assert fake.is_record(target)
      assert change
        == ports.Change(
          version: 2,
          sha256: "abc",
          step: expected,
          person: "ann",
        )
      Ok(domain.Done)
    })
  assert change(store, 2, "abc", step, "ann") == Ok(registry.Done)
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  let store = fake.unreachable()
  assert change(store, 0, "abc", registry.Submit, "ann")
    == Error(registry.Invalid("version"))
  assert change(store, 1, "", registry.Submit, "ann")
    == Error(registry.Invalid("sha256"))
  assert change(store, 1, "abc", registry.Submit, "")
    == Error(registry.Invalid("person"))
}

pub fn store_errors_stay_typed_test() -> Nil {
  use #(error, refusal) <- list.each(fake.errors())
  let store =
    ports.Store(..fake.unreachable(), change_state: fn(_, _) { Error(error) })
  assert change(store, 1, "abc", registry.Submit, "ann") == Error(refusal)
}
