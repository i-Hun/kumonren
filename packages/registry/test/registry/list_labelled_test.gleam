//// Behaviour of the list slice with a fake store.

import gleam/list
import registry
import registry/domain
import registry/fake
import registry/ports

fn labelled(
  store: registry.Store,
  scopes: List(String),
  singles: List(#(String, String)),
  label: String,
) -> Result(List(#(registry.Record, registry.Version)), registry.Refusal) {
  registry.list_labelled(store, scopes:, kind: registry.Skill, singles:, label:)
}

pub fn a_checked_question_reaches_the_store_test() -> Nil {
  let stored = fake.stored(3, domain.Published, "text")
  let store =
    ports.Store(..fake.unreachable(), list_labelled: fn(wanted) {
      assert wanted
        == ports.Wanted(
          scopes: ["team/finance"],
          kind: domain.Skill,
          singles: [#("team/sales", "quote")],
          label: "production",
        )
      Ok([
        domain.Listed(
          scope: "team/finance",
          name: "month-report",
          version: stored,
        ),
      ])
    })
  let assert Ok([#(record, version)]) =
    labelled(store, fake.scopes, [#("team/sales", "quote")], "production")
  assert record == fake.record
  assert #(version.number, version.state, version.sha256)
    == #(3, registry.Published, stored.sha256)
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  let store = fake.unreachable()
  assert labelled(store, ["a b"], [], "p") == Error(registry.Invalid("scopes"))
  assert labelled(store, [], [#("", "a")], "p")
    == Error(registry.Invalid("scope"))
  assert labelled(store, [], [#("a", "")], "p")
    == Error(registry.Invalid("name"))
  assert labelled(store, [], [], "") == Error(registry.Invalid("label"))
}

pub fn store_errors_stay_typed_test() -> Nil {
  use #(error, refusal) <- list.each(fake.errors())
  let store =
    ports.Store(..fake.unreachable(), list_labelled: fn(_) { Error(error) })
  assert labelled(store, [], [], "production") == Error(refusal)
}
