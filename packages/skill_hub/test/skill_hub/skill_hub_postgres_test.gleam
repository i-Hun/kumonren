//// Skills on a real PostgreSQL together with the registry. `DATABASE_URL` must
//// point at a disposable database with every migration applied.

import gleam/list
import gleam/option.{None, Some}
import pog
import registry
import skill_erasure
import skill_hub
import skill_hub/database
import skill_hub/database/sql
import skill_hub/fake
import storage

pub fn a_failed_card_insert_leaves_the_version_in_review_test() -> Nil {
  use database <- database.with_db
  let store = skill_hub.postgres(database)
  let scope = database.fresh()
  let assert Ok(registry.Done) =
    database.save(store, scope, 1, database.skill(scope))
  let assert Ok(registry.Done) = database.step(store, scope, 1, registry.Submit)
  let sha256 = database.inspect(store, scope, 1).sha256

  let assert Error(failed) =
    storage.transaction(
      database,
      fn(_) { panic as "fixture transaction failed" },
      fn(tx) {
        let assert Ok(_) = sql.refuse_card_insert(tx)
        Error(database.step(skill_hub.postgres(tx), scope, 1, registry.Publish))
      },
    )
  assert failed
    == Error(
      skill_hub.Refused(registry.Failed(
        detail: "constraint fixture_refuses_card",
      )),
    )
  assert states(database, scope) == [registry.InReview]
  assert database.cards(database, sha256) == 0
  assert database.step(store, scope, 1, registry.Publish) == Ok(registry.Done)
  assert states(database, scope) == [registry.Published]
  assert database.cards(database, sha256) == 1
}

pub fn a_checked_skill_is_published_and_read_test() -> Nil {
  use database <- database.with_db
  let store = skill_hub.postgres(database)
  let scope = database.fresh()
  assert database.save(store, scope, 1, database.skill(scope))
    == Ok(registry.Done)
  let found = database.inspect(store, scope, 1)
  assert #(found.files, found.findings) == #(database.skill(scope), [])
  assert database.step(store, scope, 1, registry.Submit) == Ok(registry.Done)
  assert database.read(store, [scope], scope)
    == Error(skill_hub.Refused(registry.NotFound))
  assert database.cards(database, found.sha256) == 0
  assert database.step(store, scope, 1, registry.Publish) == Ok(registry.Done)
  assert database.step(store, scope, 1, registry.Publish)
    == Ok(registry.Repeated)
  assert database.cards(database, found.sha256) == 1
  assert database.label(database, scope) == Ok(registry.Done)
  assert database.read(store, [scope], scope)
    == Ok(skill_hub.Skill(
      name: "month-report",
      description: fake.card.description,
      version: 1,
      sha256: found.sha256,
      files: database.skill(scope),
      agent: False,
    ))
  // For anyone else there is no such skill.
  assert database.read(store, ["team/other"], scope)
    == Error(skill_hub.Refused(registry.NotFound))
}

pub fn a_published_agent_stays_one_test() -> Nil {
  use database <- database.with_db
  let store = skill_hub.postgres(database)
  let scope = database.fresh()
  let text =
    "---\nname: month-report\ndescription: Of " <> scope <> ".\n---\nDo it.\n"
  let files = [skill_hub.File("AGENT.md", text)]
  let assert Ok(_) = database.save(store, scope, 1, files)
  let assert Ok(_) = database.step(store, scope, 1, registry.Submit)
  let assert Ok(_) = database.step(store, scope, 1, registry.Publish)
  let assert Ok(_) = database.label(database, scope)
  let assert Ok(found) = database.read(store, [scope], scope)
  assert #(found.agent, found.files) == #(True, files)
  let assert Ok([listed]) =
    skill_hub.find_skills(
      store,
      scopes: [scope],
      label: "production",
      words: "",
    )
  assert listed.agent
}

pub fn a_bad_draft_never_leaves_its_state_test() -> Nil {
  use database <- database.with_db
  let store = skill_hub.postgres(database)
  let scope = database.fresh()
  let bad = [skill_hub.File("run.sh", "a"), ..database.skill(scope)]
  let finding = skill_hub.Finding("run.sh", "format_not_allowed", "")
  let assert Ok(_) = database.save(store, scope, 1, bad)
  assert database.inspect(store, scope, 1).findings == [finding]
  assert database.step(store, scope, 1, registry.Submit)
    == Error(skill_hub.CheckFailed([finding]))
  assert states(database, scope) == [registry.Draft]
}

/// Somebody sends the text to review past this module.
pub fn a_bad_text_in_review_can_only_be_rejected_test() -> Nil {
  use database <- database.with_db
  let store = skill_hub.postgres(database)
  let scope = database.fresh()
  let sha256 = past_the_check(database, scope, [registry.Submit])
  assert database.step(store, scope, 1, registry.Publish)
    == Error(skill_hub.CheckFailed([skill_hub.Finding("", "not_a_skill", "")]))
  assert states(database, scope) == [registry.InReview]
  assert database.cards(database, sha256) == 0
  assert database.step(store, scope, 1, registry.Reject) == Ok(registry.Done)
  assert states(database, scope) == [registry.Rejected]
}

pub fn a_text_published_past_the_check_is_not_given_out_test() -> Nil {
  use database <- database.with_db
  let store = skill_hub.postgres(database)
  let scope = database.fresh()
  let _ = past_the_check(database, scope, [registry.Submit, registry.Publish])
  let assert Ok(registry.Done) = database.label(database, scope)
  assert database.read(store, [scope], scope) == Error(skill_hub.NeverChecked)
}

pub fn the_text_that_was_seen_is_the_one_that_is_submitted_test() -> Nil {
  use database <- database.with_db
  let store = skill_hub.postgres(database)
  let scope = database.fresh()
  let assert Ok(_) = database.save(store, scope, 1, database.skill(scope))
  let seen = database.inspect(store, scope, 1).sha256
  let assert Ok(_) =
    skill_hub.save_draft(
      store,
      scopes: [scope],
      scope:,
      name: "month-report",
      version: 1,
      files: database.skill("other"),
      seen: Some(seen),
      person: "ann",
    )
  assert skill_hub.change_state(
      store,
      scopes: [scope],
      scope:,
      name: "month-report",
      version: 1,
      sha256: seen,
      step: registry.Submit,
      person: "bob",
    )
    == Error(skill_hub.Refused(registry.TextChanged))
  let fresh = database.inspect(store, scope, 1).sha256
  let assert Ok(registry.Done) = database.step(store, scope, 1, registry.Submit)
  assert skill_hub.change_state(
      store,
      scopes: [scope],
      scope:,
      name: "month-report",
      version: 1,
      sha256: seen,
      step: registry.Publish,
      person: "bob",
    )
    == Error(skill_hub.Refused(registry.TextChanged))
  assert database.cards(database, fresh) == 0
}

pub fn equal_texts_share_a_card_that_never_changes_test() -> Nil {
  use database <- database.with_db
  let store = skill_hub.postgres(database)
  let text = database.skill(database.fresh())
  let scopes = [database.fresh(), database.fresh()]
  let digests =
    list.map(scopes, fn(scope) {
      let assert Ok(_) = database.save(store, scope, 1, text)
      let assert Ok(_) = database.step(store, scope, 1, registry.Submit)
      assert database.step(store, scope, 1, registry.Publish)
        == Ok(registry.Done)
      database.inspect(store, scope, 1).sha256
    })
  let assert [digest, ..] = digests
  assert list.unique(digests) == [digest]
  let assert Error(pog.PostgresqlError(..)) = sql.change_card(database, digest)
  assert database.cards(database, digest) == 1
  // Only erasure takes a card away.
  assert skill_erasure.cards(database, [digest]) == Ok(Nil)
  assert database.cards(database, digest) == 0
}

fn states(database: pog.Connection, scope: String) -> List(registry.State) {
  let assert Ok(history) =
    registry.read_history(
      registry.postgres(database),
      scopes: [scope],
      record: database.record(scope),
    )
  list.map(history.versions, fn(version) { version.state })
}

/// Takes a text that is not a skill through the registry alone.
fn past_the_check(
  database: pog.Connection,
  scope: String,
  steps: List(registry.Step),
) -> String {
  let versions = registry.postgres(database)
  let assert Ok(_) =
    registry.save_draft(
      versions,
      scopes: [scope],
      record: database.record(scope),
      version: 1,
      body: "not a skill of " <> scope,
      seen: None,
      person: "eve",
    )
  let assert Ok(#(version, _)) =
    registry.read_version(
      versions,
      scopes: [scope],
      record: database.record(scope),
      selector: registry.Numbered(1),
    )
  list.each(steps, fn(step) {
    let assert Ok(registry.Done) =
      registry.change_state(
        versions,
        scopes: [scope],
        record: database.record(scope),
        version: 1,
        sha256: version.sha256,
        step:,
        person: "eve",
      )
  })
  version.sha256
}
