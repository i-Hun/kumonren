//// A card for a different skill must not make raw published text usable.

import gleam/option.{None}
import pog
import registry
import skill_hub
import skill_hub/database

pub fn a_card_belongs_to_the_name_it_was_checked_under_test() -> Nil {
  use database <- database.with_db
  let store = skill_hub.postgres(database)
  let scope = database.fresh()
  database.in_use(database, scope)
  let name = "other-report"
  publish_under_another_name(database, scope, name)
  assert skill_hub.read_skill(
      store,
      scopes: [scope],
      scope:,
      name:,
      label: "production",
    )
    == Error(skill_hub.NeverChecked)
  let assert Ok([listed]) =
    skill_hub.find_skills(
      store,
      scopes: [scope],
      label: "production",
      words: "",
    )
  assert listed.name == "month-report"
}

pub fn a_share_matches_both_the_scope_and_the_name_test() -> Nil {
  use database <- database.with_db
  let store = skill_hub.postgres(database)
  let owner = database.fresh()
  let other_owner = database.fresh()
  let reader = database.fresh()
  let other_name = "other-report"
  database.in_use(database, owner)
  database.in_use(database, other_owner)
  publish_under_another_name(database, owner, other_name)

  assert skill_hub.change_access(
      store,
      scopes: [owner],
      scope: owner,
      name: "month-report",
      with: reader,
      grant: skill_hub.given,
      seen: 0,
      person: "ann",
    )
    == Ok(registry.Done)
  let assert Ok(expected) = database.read(store, [owner], owner)
  assert database.read(store, [reader], owner) == Ok(expected)
  assert database.read(store, [reader], other_owner)
    == Error(skill_hub.Refused(registry.NotFound))
  assert skill_hub.read_skill(
      store,
      scopes: [reader],
      scope: owner,
      name: other_name,
      label: "production",
    )
    == Error(skill_hub.Refused(registry.NotFound))
}

/// The registry can publish the same text under a second name without checking it.
fn publish_under_another_name(
  database: pog.Connection,
  scope: String,
  name: String,
) -> Nil {
  let versions = registry.postgres(database)
  let assert Ok(#(checked, body)) =
    registry.read_version(
      versions,
      scopes: [scope],
      record: database.record(scope),
      selector: registry.Labelled("production"),
    )
  let record = registry.Record(scope:, kind: registry.Skill, name:)
  let assert Ok(registry.Done) =
    registry.save_draft(
      versions,
      scopes: [scope],
      record:,
      version: 1,
      body:,
      seen: None,
      person: "ann",
    )
  let step = fn(step) {
    assert registry.change_state(
        versions,
        scopes: [scope],
        record:,
        version: 1,
        sha256: checked.sha256,
        step:,
        person: "ann",
      )
      == Ok(registry.Done)
  }
  step(registry.Submit)
  step(registry.Publish)
  let assert Ok(registry.Done) =
    registry.move_label(
      versions,
      scopes: [scope],
      record:,
      label: "production",
      version: 1,
      seen: 0,
      person: "ann",
    )
  Nil
}
