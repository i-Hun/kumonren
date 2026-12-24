//// Behaviour of the move slice with a fake store.

import gleam/list
import registry
import registry/domain
import registry/fake
import registry/ports

fn move(
  store: registry.Store,
  label: String,
  version: Int,
  seen: Int,
  person: String,
) -> Result(registry.Outcome, registry.Refusal) {
  registry.move_label(
    store,
    scopes: fake.scopes,
    record: fake.record,
    label:,
    version:,
    seen:,
    person:,
  )
}

pub fn a_checked_move_reaches_the_store_test() -> Nil {
  let store =
    ports.Store(..fake.unreachable(), move_label: fn(target, move) {
      assert fake.is_record(target)
      assert move
        == ports.LabelMove(
          label: "production",
          version: 2,
          seen: 0,
          person: "ann",
        )
      Ok(domain.Done)
    })
  assert move(store, "production", 2, 0, "ann") == Ok(registry.Done)
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  let store = fake.unreachable()
  assert move(store, "", 1, 0, "ann") == Error(registry.Invalid("label"))
  assert move(store, "p", 0, 0, "ann") == Error(registry.Invalid("version"))
  assert move(store, "p", 1, -1, "ann") == Error(registry.Invalid("seen"))
  assert move(store, "p", 1, 0, "") == Error(registry.Invalid("person"))
}

pub fn store_errors_stay_typed_test() -> Nil {
  use #(error, refusal) <- list.each(fake.errors())
  let store =
    ports.Store(..fake.unreachable(), move_label: fn(_, _) { Error(error) })
  assert move(store, "production", 1, 0, "ann") == Error(refusal)
}
