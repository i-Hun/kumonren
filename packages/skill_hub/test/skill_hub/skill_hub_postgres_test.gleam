//// Skills on a real PostgreSQL together with the registry. `DATABASE_URL` must
//// point at a disposable database with every migration applied.

import envoy
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import pog
import registry
import skill_hub
import skill_hub/db/sql
import skill_hub/fake
import storage

fn with_db(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("test_pool"), url, 4)
  let assert Ok(started) = pog.start(config)
  run(started.data)
  process.send_exit(started.pid)
}

/// A scope that no other test uses.
fn fresh() -> String {
  "team/" <> int.to_string(int.random(1_000_000_000))
}

/// Equal texts have one card, so a test that counts cards needs its own text.
fn skill(scope: String) -> List(skill_hub.File) {
  [
    skill_hub.File("SKILL.md", fake.instructions),
    skill_hub.File("docs/team.md", scope),
  ]
}

fn save(
  store: skill_hub.Store,
  scope: String,
  version: Int,
  files: List(skill_hub.File),
) -> Result(registry.Outcome, skill_hub.Refusal) {
  skill_hub.save_draft(
    store,
    scopes: [scope],
    scope:,
    name: "month-report",
    version:,
    files:,
    seen: None,
    person: "ann",
  )
}

fn inspect(
  store: skill_hub.Store,
  scope: String,
  version: Int,
) -> skill_hub.Inspection {
  let assert Ok(found) =
    skill_hub.inspect(
      store,
      scopes: [scope],
      scope:,
      name: "month-report",
      version:,
    )
  found
}

fn step(
  store: skill_hub.Store,
  scope: String,
  version: Int,
  step: registry.Step,
) -> Result(registry.Outcome, skill_hub.Refusal) {
  skill_hub.change_state(
    store,
    scopes: [scope],
    scope:,
    name: "month-report",
    version:,
    sha256: inspect(store, scope, version).sha256,
    step:,
    person: "bob",
  )
}

fn read(
  store: skill_hub.Store,
  scopes: List(String),
  scope: String,
) -> Result(skill_hub.Skill, skill_hub.Refusal) {
  skill_hub.read_skill(
    store,
    scopes:,
    scope:,
    name: "month-report",
    label: "production",
  )
}

fn record(scope: String) -> registry.Record {
  registry.Record(scope:, kind: registry.Skill, name: "month-report")
}

fn label(
  db: pog.Connection,
  scope: String,
) -> Result(registry.Outcome, registry.Refusal) {
  registry.move_label(
    registry.postgres(db),
    scopes: [scope],
    record: record(scope),
    label: "production",
    version: 1,
    seen: 0,
    person: "ann",
  )
}

fn cards(db: pog.Connection, sha256: String) -> Int {
  let assert Ok(pog.Returned(rows: [row], ..)) = sql.count_cards(db, sha256)
  row.found
}

pub fn a_checked_skill_is_published_and_read_test() {
  use db <- with_db
  let store = skill_hub.postgres(db)
  let scope = fresh()
  assert save(store, scope, 1, skill(scope)) == Ok(registry.Done)
  let found = inspect(store, scope, 1)
  assert #(found.files, found.findings) == #(skill(scope), [])
  assert step(store, scope, 1, registry.Submit) == Ok(registry.Done)
  assert read(store, [scope], scope)
    == Error(skill_hub.Refused(registry.NotFound))
  assert cards(db, found.sha256) == 0
  assert step(store, scope, 1, registry.Publish) == Ok(registry.Done)
  assert step(store, scope, 1, registry.Publish) == Ok(registry.Repeated)
  assert cards(db, found.sha256) == 1
  assert label(db, scope) == Ok(registry.Done)
  assert read(store, [scope], scope)
    == Ok(skill_hub.Skill(
      name: "month-report",
      description: fake.card.description,
      version: 1,
      sha256: found.sha256,
      files: skill(scope),
    ))
  // For anyone else there is no such skill.
  assert read(store, ["team/other"], scope)
    == Error(skill_hub.Refused(registry.NotFound))
}

pub fn a_bad_draft_never_leaves_its_state_test() {
  use db <- with_db
  let store = skill_hub.postgres(db)
  let scope = fresh()
  let bad = [skill_hub.File("run.sh", "a"), ..skill(scope)]
  let finding = skill_hub.Finding("run.sh", "format_not_allowed", "")
  let assert Ok(_) = save(store, scope, 1, bad)
  assert inspect(store, scope, 1).findings == [finding]
  assert step(store, scope, 1, registry.Submit)
    == Error(skill_hub.CheckFailed([finding]))
  assert states(db, scope) == [registry.Draft]
}

/// Somebody sends the text to review past this module.
pub fn a_bad_text_in_review_can_only_be_rejected_test() {
  use db <- with_db
  let store = skill_hub.postgres(db)
  let scope = fresh()
  let sha256 = past_the_check(db, scope, [registry.Submit])
  assert step(store, scope, 1, registry.Publish)
    == Error(skill_hub.CheckFailed([skill_hub.Finding("", "not_a_skill", "")]))
  assert states(db, scope) == [registry.InReview]
  assert cards(db, sha256) == 0
  assert step(store, scope, 1, registry.Reject) == Ok(registry.Done)
  assert states(db, scope) == [registry.Rejected]
}

pub fn a_text_published_past_the_check_is_not_given_out_test() {
  use db <- with_db
  let store = skill_hub.postgres(db)
  let scope = fresh()
  let _ = past_the_check(db, scope, [registry.Submit, registry.Publish])
  let assert Ok(registry.Done) = label(db, scope)
  assert read(store, [scope], scope) == Error(skill_hub.NeverChecked)
}

pub fn the_text_that_was_seen_is_the_one_that_is_submitted_test() {
  use db <- with_db
  let store = skill_hub.postgres(db)
  let scope = fresh()
  let assert Ok(_) = save(store, scope, 1, skill(scope))
  let seen = inspect(store, scope, 1).sha256
  let assert Ok(_) =
    skill_hub.save_draft(
      store,
      scopes: [scope],
      scope:,
      name: "month-report",
      version: 1,
      files: skill("other"),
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

pub fn equal_texts_share_a_card_that_never_changes_test() {
  use db <- with_db
  let store = skill_hub.postgres(db)
  let text = skill(fresh())
  let scopes = [fresh(), fresh()]
  let digests =
    list.map(scopes, fn(scope) {
      let assert Ok(_) = save(store, scope, 1, text)
      let assert Ok(_) = step(store, scope, 1, registry.Submit)
      assert step(store, scope, 1, registry.Publish) == Ok(registry.Done)
      inspect(store, scope, 1).sha256
    })
  let assert [digest, ..] = digests
  assert list.unique(digests) == [digest]
  let assert Error(pog.PostgresqlError(..)) = sql.change_card(db, digest)
  let assert Error(pog.PostgresqlError(..)) = sql.delete_card(db, digest)
  assert cards(db, digest) == 1
}

fn states(db: pog.Connection, scope: String) -> List(registry.State) {
  let assert Ok(history) =
    registry.read_history(
      registry.postgres(db),
      scopes: [scope],
      record: record(scope),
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
      record: record(scope),
      version: 1,
      body: "not a skill of " <> scope,
      seen: None,
      person: "eve",
    )
  let assert Ok(#(version, _)) =
    registry.read_version(
      versions,
      scopes: [scope],
      record: record(scope),
      selector: registry.Numbered(1),
    )
  list.each(steps, fn(step) {
    let assert Ok(registry.Done) =
      registry.change_state(
        versions,
        scopes: [scope],
        record: record(scope),
        version: 1,
        sha256: version.sha256,
        step:,
        person: "eve",
      )
  })
  version.sha256
}
