//// Input checks for saving a draft.

import gleam/option.{type Option, None, Some}
import gleam/string
import registry
import registry/database

fn save(
  store: registry.Store,
  record: registry.Record,
  body: String,
  seen: Option(String),
) -> Result(registry.Outcome, registry.Refusal) {
  registry.save_draft(
    store,
    scopes: [record.scope],
    record:,
    version: 2,
    body:,
    seen:,
    person: "ann",
  )
}

pub fn a_retried_replacement_keeps_the_same_draft_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  database.publish(store, record, 1, "original")
  let assert Ok(registry.Done) = database.start(store, record, 2, "first draft")
  let seen = Some(database.digest("first draft"))
  assert save(store, record, "text", seen) == Ok(registry.Done)
  assert save(store, record, "text", seen) == Ok(registry.Repeated)
  assert database.text(store, record, registry.Numbered(2)) == Ok("text")
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  let store = database.unstarted_store()
  let record = database.fresh()
  assert save(store, record, "", None) == Error(registry.Invalid("body"))
  assert save(store, record, "a\u{0000}b", None)
    == Error(registry.Invalid("body"))
  assert save(store, record, string.repeat("a", 1_000_001), None)
    == Error(registry.Invalid("body"))
  assert save(store, record, "text", Some(""))
    == Error(registry.Invalid("seen"))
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
