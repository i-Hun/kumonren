//// Behaviour of the slice that lists newest versions, with a fake store.

import gleam/list
import registry
import registry/domain
import registry/fake
import registry/ports

pub fn records_come_with_their_newest_version_test() -> Nil {
  let stored = fake.stored(3, domain.Draft, "text")
  let store =
    ports.Store(..fake.unreachable(), list_newest: fn(scopes, kind) {
      assert scopes == fake.scopes
      assert kind == domain.Skill
      Ok([
        domain.Listed(
          scope: "team/finance",
          name: "month-report",
          version: stored,
        ),
      ])
    })
  let assert Ok([#(record, version)]) =
    registry.list_newest(store, scopes: fake.scopes, kind: registry.Skill)
  assert record == fake.record
  assert #(version.number, version.state) == #(3, registry.Draft)
}

pub fn an_invalid_scope_never_reaches_the_store_test() -> Nil {
  assert registry.list_newest(
      fake.unreachable(),
      scopes: ["a b"],
      kind: registry.Skill,
    )
    == Error(registry.Invalid("scopes"))
}

pub fn store_errors_stay_typed_test() -> Nil {
  use #(error, refusal) <- list.each(fake.errors())
  let store =
    ports.Store(..fake.unreachable(), list_newest: fn(_, _) { Error(error) })
  assert registry.list_newest(store, scopes: [], kind: registry.Skill)
    == Error(refusal)
}
