//// Behaviour of the read slice with a fake store.

import gleam/list
import registry
import registry/domain
import registry/fake
import registry/ports

fn read(
  store: registry.Store,
  selector: registry.Selector,
) -> Result(#(registry.Version, String), registry.Refusal) {
  registry.read_version(
    store,
    scopes: fake.scopes,
    record: fake.record,
    selector:,
  )
}

pub fn a_version_comes_with_its_text_test() -> Nil {
  use #(selector, expected) <- list.each([
    #(registry.Numbered(3), domain.Numbered(3)),
    #(registry.Labelled("production"), domain.Labelled("production")),
  ])
  let stored = fake.stored(3, domain.Published, "text")
  let store =
    ports.Store(..fake.unreachable(), read_version: fn(target, selector) {
      assert fake.is_record(target)
      assert selector == expected
      Ok(#(stored, "text"))
    })
  assert read(store, selector)
    == Ok(#(
      registry.Version(
        number: 3,
        state: registry.Published,
        sha256: stored.sha256,
        author: "ann",
        changed_by: "bob",
        changed_at: stored.changed_at,
      ),
      "text",
    ))
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  assert read(fake.unreachable(), registry.Numbered(0))
    == Error(registry.Invalid("version"))
  assert read(fake.unreachable(), registry.Labelled(""))
    == Error(registry.Invalid("label"))
}

pub fn store_errors_stay_typed_test() -> Nil {
  use #(error, refusal) <- list.each(fake.errors())
  let store =
    ports.Store(..fake.unreachable(), read_version: fn(_, _) { Error(error) })
  assert read(store, registry.Numbered(1)) == Error(refusal)
}
