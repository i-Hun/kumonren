//// Skills on a real PostgreSQL together with the registry. `DATABASE_URL` must
//// point at a disposable database with every migration applied.

import gleam/list
import gleam/option.{None, Some}
import pog
import registry
import skill_erasure
import skill_hub
import skill_hub/db
import skill_hub/db/sql
import skill_hub/fake

pub fn a_checked_skill_is_published_and_read_test() -> Nil {
  use db <- db.with_db
  let store = skill_hub.postgres(db)
  let scope = db.fresh()
  assert db.save(store, scope, 1, db.skill(scope)) == Ok(registry.Done)
  let found = db.inspect(store, scope, 1)
  assert #(found.files, found.findings) == #(db.skill(scope), [])
  assert db.step(store, scope, 1, registry.Submit) == Ok(registry.Done)
  assert db.read(store, [scope], scope)
    == Error(skill_hub.Refused(registry.NotFound))
  assert db.cards(db, found.sha256) == 0
  assert db.step(store, scope, 1, registry.Publish) == Ok(registry.Done)
  assert db.step(store, scope, 1, registry.Publish) == Ok(registry.Repeated)
  assert db.cards(db, found.sha256) == 1
  assert db.label(db, scope) == Ok(registry.Done)
  assert db.read(store, [scope], scope)
    == Ok(skill_hub.Skill(
      name: "month-report",
      description: fake.card.description,
      version: 1,
      sha256: found.sha256,
      files: db.skill(scope),
      agent: False,
    ))
  // For anyone else there is no such skill.
  assert db.read(store, ["team/other"], scope)
    == Error(skill_hub.Refused(registry.NotFound))
}

pub fn a_published_agent_stays_one_test() -> Nil {
  use db <- db.with_db
  let store = skill_hub.postgres(db)
  let scope = db.fresh()
  let text =
    "---\nname: month-report\ndescription: Of " <> scope <> ".\n---\nDo it.\n"
  let files = [skill_hub.File("AGENT.md", text)]
  let assert Ok(_) = db.save(store, scope, 1, files)
  let assert Ok(_) = db.step(store, scope, 1, registry.Submit)
  let assert Ok(_) = db.step(store, scope, 1, registry.Publish)
  let assert Ok(_) = db.label(db, scope)
  let assert Ok(found) = db.read(store, [scope], scope)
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
  use db <- db.with_db
  let store = skill_hub.postgres(db)
  let scope = db.fresh()
  let bad = [skill_hub.File("run.sh", "a"), ..db.skill(scope)]
  let finding = skill_hub.Finding("run.sh", "format_not_allowed", "")
  let assert Ok(_) = db.save(store, scope, 1, bad)
  assert db.inspect(store, scope, 1).findings == [finding]
  assert db.step(store, scope, 1, registry.Submit)
    == Error(skill_hub.CheckFailed([finding]))
  assert states(db, scope) == [registry.Draft]
}

/// Somebody sends the text to review past this module.
pub fn a_bad_text_in_review_can_only_be_rejected_test() -> Nil {
  use db <- db.with_db
  let store = skill_hub.postgres(db)
  let scope = db.fresh()
  let sha256 = past_the_check(db, scope, [registry.Submit])
  assert db.step(store, scope, 1, registry.Publish)
    == Error(skill_hub.CheckFailed([skill_hub.Finding("", "not_a_skill", "")]))
  assert states(db, scope) == [registry.InReview]
  assert db.cards(db, sha256) == 0
  assert db.step(store, scope, 1, registry.Reject) == Ok(registry.Done)
  assert states(db, scope) == [registry.Rejected]
}

pub fn a_text_published_past_the_check_is_not_given_out_test() -> Nil {
  use db <- db.with_db
  let store = skill_hub.postgres(db)
  let scope = db.fresh()
  let _ = past_the_check(db, scope, [registry.Submit, registry.Publish])
  let assert Ok(registry.Done) = db.label(db, scope)
  assert db.read(store, [scope], scope) == Error(skill_hub.NeverChecked)
}

pub fn the_text_that_was_seen_is_the_one_that_is_submitted_test() -> Nil {
  use db <- db.with_db
  let store = skill_hub.postgres(db)
  let scope = db.fresh()
  let assert Ok(_) = db.save(store, scope, 1, db.skill(scope))
  let seen = db.inspect(store, scope, 1).sha256
  let assert Ok(_) =
    skill_hub.save_draft(
      store,
      scopes: [scope],
      scope:,
      name: "month-report",
      version: 1,
      files: db.skill("other"),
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
}

pub fn equal_texts_share_a_card_that_never_changes_test() -> Nil {
  use db <- db.with_db
  let store = skill_hub.postgres(db)
  let text = db.skill(db.fresh())
  let scopes = [db.fresh(), db.fresh()]
  let digests =
    list.map(scopes, fn(scope) {
      let assert Ok(_) = db.save(store, scope, 1, text)
      let assert Ok(_) = db.step(store, scope, 1, registry.Submit)
      assert db.step(store, scope, 1, registry.Publish) == Ok(registry.Done)
      db.inspect(store, scope, 1).sha256
    })
  let assert [digest, ..] = digests
  assert list.unique(digests) == [digest]
  let assert Error(pog.PostgresqlError(..)) = sql.change_card(db, digest)
  assert db.cards(db, digest) == 1
  // Only erasure takes a card away (ADR-0103).
  assert skill_erasure.cards(db, [digest]) == Ok(Nil)
  assert db.cards(db, digest) == 0
}

fn states(db: pog.Connection, scope: String) -> List(registry.State) {
  let assert Ok(history) =
    registry.read_history(
      registry.postgres(db),
      scopes: [scope],
      record: db.record(scope),
    )
  list.map(history.versions, fn(version) { version.state })
}

/// Takes a text that is not a skill through the registry alone.
fn past_the_check(
  db: pog.Connection,
  scope: String,
  steps: List(registry.Step),
) -> String {
  let versions = registry.postgres(db)
  let assert Ok(_) =
    registry.save_draft(
      versions,
      scopes: [scope],
      record: db.record(scope),
      version: 1,
      body: "not a skill of " <> scope,
      seen: None,
      person: "eve",
    )
  let assert Ok(#(version, _)) =
    registry.read_version(
      versions,
      scopes: [scope],
      record: db.record(scope),
      selector: registry.Numbered(1),
    )
  list.each(steps, fn(step) {
    let assert Ok(registry.Done) =
      registry.change_state(
        versions,
        scopes: [scope],
        record: db.record(scope),
        version: 1,
        sha256: version.sha256,
        step:,
        person: "eve",
      )
  })
  version.sha256
}
