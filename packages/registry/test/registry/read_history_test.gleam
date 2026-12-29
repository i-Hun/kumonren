//// Behaviour of the history slice with a fake store.

import gleam/list
import registry
import registry/domain
import registry/fake
import registry/ports

fn history(
  store: registry.Store,
) -> Result(registry.History, registry.Refusal) {
  registry.read_history(store, scopes: fake.scopes, record: fake.record)
}

pub fn versions_and_moves_reach_the_caller_test() -> Nil {
  let version = fake.stored(1, domain.Published, "text")
  let store =
    ports.Store(..fake.unreachable(), read_history: fn(target) {
      assert fake.is_record(target)
      Ok(
        domain.History(versions: [version], moves: [
          domain.Move(
            label: "production",
            number: 1,
            version: 1,
            moved_by: "ann",
            moved_at: version.changed_at,
          ),
        ]),
      )
    })
  let assert Ok(registry.History(versions: [found], moves: [move])) =
    history(store)
  assert #(found.number, found.state, found.author, found.changed_by)
    == #(1, registry.Published, "ann", "bob")
  assert move
    == registry.Move(
      label: "production",
      number: 1,
      version: 1,
      moved_by: "ann",
      moved_at: version.changed_at,
    )
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  assert registry.read_history(
      fake.unreachable(),
      scopes: [],
      record: registry.Record(..fake.record, name: ""),
    )
    == Error(registry.Invalid("name"))
}

pub fn store_errors_stay_typed_test() -> Nil {
  use #(error, refusal) <- list.each(fake.errors())
  let store =
    ports.Store(..fake.unreachable(), read_history: fn(_) { Error(error) })
  assert history(store) == Error(refusal)
}
