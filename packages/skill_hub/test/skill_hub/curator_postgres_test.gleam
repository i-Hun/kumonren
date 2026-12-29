//// What the curator keeps, on a real PostgreSQL.

import gleam/list
import gleam/option.{None, Some}
import skill_curation
import skill_curator
import skill_erasure
import skill_hub
import skill_hub/database
import storage

pub fn an_archived_skill_is_neither_found_nor_read_until_restored_test() -> Nil {
  use db <- database.with_db
  let store = skill_hub.postgres(db)
  let scope = database.fresh()
  database.in_use(db, scope)
  let found = fn() {
    let assert Ok(found) =
      skill_hub.find_skills(
        store,
        scopes: [scope],
        label: "production",
        words: "",
      )
    list.length(found)
  }
  let read = fn() {
    skill_hub.read_skill(
      store,
      scopes: [scope],
      scope:,
      name: "month-report",
      label: "production",
    )
  }
  assert found() == 1
  let archive = fn(archived) {
    skill_curator.archive(
      db,
      scope,
      "month-report",
      archived:,
      run: None,
      by: "a",
    )
  }
  let assert Ok(True) = archive(True)
  let assert Ok(False) = archive(True)
  assert found() == 0
  let assert Error(_) = read()
  let assert Ok([archived]) = skill_curator.archived(db, [scope])
  assert archived.name == "month-report"
  let assert Ok(True) = archive(False)
  assert found() == 1
  let assert Ok(_) = read()
  assert skill_curator.archived(db, [scope]) == Ok([])
}

pub fn archive_cas_rejects_a_stale_revision_after_restore_test() -> Nil {
  use db <- database.with_db
  let scope = database.fresh()
  let name = "month-report"
  database.in_use(db, scope)

  let state = fn() { skill_curator.archive_state(db, scope, name) }
  let set = fn(archived) {
    skill_curator.archive(db, scope, name, archived:, run: None, by: "a")
  }
  let archive = fn(revision) {
    skill_curator.archive_if_revision(
      db,
      scope,
      name,
      archived: True,
      revision:,
      run: None,
      by: "a",
    )
  }

  assert state() == Ok(#(0, False))
  assert set(True) == Ok(True)
  assert set(False) == Ok(True)
  assert archive(0) == Ok(None)
  assert state() == Ok(#(2, False))
  let both = database.at_once([fn() { archive(2) }, fn() { archive(2) }])
  assert both == [Ok(Some(True)), Ok(None)]
    || both == [Ok(None), Ok(Some(True))]
  assert archive(3) == Ok(Some(False))
  assert state() == Ok(#(3, True))
}

pub fn use_exclusion_settings_and_runs_are_kept_and_erased_test() -> Nil {
  use db <- database.with_db
  let scope = "personal/" <> database.fresh()
  let assert Ok(Nil) = skill_curator.used(db, scope, "a")
  let assert Ok(Nil) = skill_curator.used(db, scope, "a")
  let assert Ok([use_]) = skill_curator.uses(db, [scope])
  assert use_.uses == 2
  let assert Ok(Nil) = skill_curator.exclude(db, scope, "a", True, by: "p")
  assert skill_curator.excluded(db, [scope]) == Ok([#(scope, "a")])
  let owner = skill_curation.owner_of(scope)
  let own =
    skill_curation.Overrides(
      ..skill_curation.unset,
      merging: Some(False),
      limit_bytes: Some(5000),
      model: Some(""),
    )
  assert skill_curator.settings(db, owner) == Ok(skill_curation.unset)
  let assert Ok(Nil) = skill_curator.save_settings(db, owner, own, by: "p")
  assert skill_curator.settings(db, owner) == Ok(own)

  let change = skill_curation.Change("a", Some(1), None, False)
  let start = fn(id) {
    skill_curator.start_run(db, id, scope, "rebuild", ["a"], [change], "m")
  }
  let first = scope <> "-1"
  assert start(first) == Ok(True)
  // One rebuild of a skill at a time.
  assert start(scope <> "-2") == Ok(False)
  let report =
    skill_curation.Report(..skill_curation.empty_report, error: Some("bad"))
  let assert Ok(True) =
    skill_curator.finish_run(
      db,
      first,
      from: "running",
      to: "failed",
      report:,
      changes: [change],
    )
  assert skill_curator.failed_rebuilds(db, scope, "a", 1) == Ok(1)
  assert skill_curator.failed_rebuilds(db, scope, "a", 2) == Ok(0)
  let assert Ok([run]) = skill_curator.runs(db, [scope], 10)
  assert run.state == "failed"
  assert run.report == report
  assert run.changes == [change]
  assert run.skills == ["a"]
  assert start(scope <> "-2") == Ok(True)

  let assert Ok(_) =
    storage.transaction(db, fn(failure) { failure }, skill_erasure.scope(
      _,
      scope:,
    ))
  assert skill_curator.uses(db, [scope]) == Ok([])
  assert skill_curator.excluded(db, [scope]) == Ok([])
  assert skill_curator.settings(db, owner) == Ok(skill_curation.unset)
  assert skill_curator.runs(db, [scope], 10) == Ok([])
}
