//// Behaviour of the save slice with a fake store.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import registry
import registry/domain
import registry/fake
import registry/ports

fn save(
  store: registry.Store,
  body: String,
  seen: Option(String),
) -> Result(registry.Outcome, registry.Refusal) {
  registry.save_draft(
    store,
    scopes: fake.scopes,
    record: fake.record,
    version: 2,
    body:,
    seen:,
    person: "ann",
  )
}

pub fn a_checked_draft_reaches_the_store_test() -> Nil {
  let store = fn(outcome) {
    ports.Store(..fake.unreachable(), save_draft: fn(target, draft) {
      assert fake.is_record(target)
      let ports.Draft(version:, text:, seen:, person:) = draft
      assert #(version, domain.body(text), seen, person)
        == #(2, "text", Some("abc"), "ann")
      Ok(outcome)
    })
  }
  assert save(store(domain.Done), "text", Some("abc")) == Ok(registry.Done)
  assert save(store(domain.Repeated), "text", Some("abc"))
    == Ok(registry.Repeated)
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  let store = fake.unreachable()
  assert save(store, "", None) == Error(registry.Invalid("body"))
  assert save(store, "a\u{0000}b", None) == Error(registry.Invalid("body"))
  assert save(store, string.repeat("a", 1_000_001), None)
    == Error(registry.Invalid("body"))
  assert save(store, "text", Some("")) == Error(registry.Invalid("seen"))
  let call = fn(scopes, record, version, person) {
    registry.save_draft(
      store,
      scopes:,
      record:,
      version:,
      body: "text",
      seen: None,
      person:,
    )
  }
  let record = fake.record
  assert call(["a b"], record, 1, "ann") == Error(registry.Invalid("scopes"))
  assert call([], registry.Record(..record, scope: ""), 1, "ann")
    == Error(registry.Invalid("scope"))
  assert call([], registry.Record(..record, name: "a b"), 1, "ann")
    == Error(registry.Invalid("name"))
  assert call([], record, 0, "ann") == Error(registry.Invalid("version"))
  assert call([], record, 3_000_000_000, "ann")
    == Error(registry.Invalid("version"))
  assert call([], record, 1, "") == Error(registry.Invalid("person"))
}

pub fn store_errors_stay_typed_test() -> Nil {
  use #(error, refusal) <- list.each(fake.errors())
  let store =
    ports.Store(..fake.unreachable(), save_draft: fn(_, _) { Error(error) })
  assert save(store, "text", None) == Error(refusal)
}
