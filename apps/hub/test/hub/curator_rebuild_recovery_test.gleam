import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleam/time/timestamp
import hub/curator/rebuild
import hub/skill_curator
import hub/skill_curator_merge_support.{type World, World} as fixture
import hub/support
import pog
import registry
import skill_curation.{Overrides}
import skill_curator as store
import skill_hub

fn detail() -> String {
  string.repeat("Some detail of the work.\n", 200)
}

fn answer(_database: pog.Connection, _scope: String, _input: String) -> String {
  fixture.rewritten([
    #(
      "SKILL.md",
      fixture.skill_md("work", "# Work\nSee [detail](detail.md).\n"),
    ),
    #("detail.md", detail()),
  ])
}

fn publish(world: World) -> Nil {
  fixture.publish(
    world.database,
    world.scope,
    "work",
    1,
    fixture.skill_md("work", "# Work\n" <> detail()),
    world.person,
  )
}

fn open_draft(world: World) -> Nil {
  let World(database:, scope:, person:, ..) = world
  let assert Ok(_) =
    skill_hub.save_draft(
      skill_hub.postgres(database),
      scopes: [scope],
      scope:,
      name: "work",
      version: 2,
      files: [skill_hub.File("SKILL.md", fixture.skill_md("work", "Draft.\n"))],
      seen: None,
      person:,
    )
  Nil
}

fn close_draft(world: World) -> Nil {
  fixture.review(world.database, world.scope, "work", 2, [
    registry.Submit,
    registry.Reject,
  ])
}

fn curate(world: World, pass: String) -> Nil {
  assert skill_curator.curate(
      world.context,
      world.scope,
      pass,
      timestamp.system_time(),
    )
    == Ok(Nil)
}

fn queued(world: World) -> Int {
  let assert Ok(found) =
    pog.query(
      "select id from jobs.oban_jobs
       where queue = 'skill_rebuild' and (args ->> 'payload')::jsonb ->> 'scope' = $1",
    )
    |> pog.parameter(pog.text(world.scope))
    |> pog.execute(world.database)
  found.count
}

pub fn an_open_draft_does_not_reserve_a_rebuild_job_test() -> Nil {
  use world <- fixture.with_world(answer)
  publish(world)
  open_draft(world)
  curate(world, "open")
  assert queued(world) == 0
  close_draft(world)
  curate(world, "closed")
  assert queued(world) == 1
  assert rebuild.run(world.context, world.scope, "work", 1) == Ok(rebuild.Done)
  assert support.count(world.sends) == 1
}

pub fn a_draft_opened_after_scheduling_does_not_hold_the_closed_skill_back_test() -> Nil {
  use world <- fixture.with_world(answer)
  publish(world)
  curate(world, "first")
  assert queued(world) == 1
  open_draft(world)
  assert rebuild.run(world.context, world.scope, "work", 1) == Ok(rebuild.Done)
  assert support.count(world.sends) == 0
  close_draft(world)
  curate(world, "closed")
  curate(world, "unchanged")
  assert queued(world) == 2
  assert rebuild.run(world.context, world.scope, "work", 1) == Ok(rebuild.Done)
  assert support.count(world.sends) == 1
}

fn curation_off(world: World, owner: String) -> Nil {
  let World(database:, context:, scope:, person:, ..) = world
  let assert Ok(previous) = store.settings(database, owner)
  let assert Ok(Nil) =
    store.save_settings(
      database,
      owner,
      Overrides(..previous, curation: Some(False)),
      by: person,
    )
  let pass =
    skill_curator.curate(context, scope, "off", timestamp.system_time())
  let outcome = rebuild.run(context, scope, "work", 1)
  let assert Ok(Nil) =
    store.save_settings(database, owner, previous, by: person)
  assert pass == Ok(Nil)
  assert outcome == Ok(rebuild.Done)
  assert support.count(world.sends) == 0
  assert queued(world) == 0
  assert fixture.runs(world) == []
  assert fixture.in_use(database, scope, "work") == Some(#(1, ["SKILL.md"]))
}

pub fn curation_off_at_the_owner_stops_personal_rebuilds_test() -> Nil {
  use world <- fixture.with_world(answer)
  publish(world)
  curation_off(world, skill_curation.owner_of(world.scope))
}

pub fn curation_off_at_the_installation_stops_team_rebuilds_test() -> Nil {
  use world <- fixture.with_team(answer)
  publish(world)
  let owner = skill_curation.owner_of(world.scope)
  let assert Ok(settings) = store.settings(world.database, owner)
  let assert Ok(Nil) =
    store.save_settings(
      world.database,
      owner,
      Overrides(..settings, curation: Some(True)),
      by: world.person,
    )
  curation_off(world, "installation")
}

pub fn an_owner_can_reenable_the_same_queued_rebuild_test() -> Nil {
  use world <- fixture.with_world(answer)
  reenable_queued(world, skill_curation.owner_of(world.scope))
}

pub fn an_installation_can_reenable_the_same_queued_rebuild_test() -> Nil {
  use world <- fixture.with_team(answer)
  let owner = skill_curation.owner_of(world.scope)
  let assert Ok(saved) = store.settings(world.database, owner)
  let assert Ok(Nil) =
    store.save_settings(
      world.database,
      owner,
      Overrides(..saved, curation: Some(True)),
      by: world.person,
    )
  reenable_queued(world, "installation")
}

fn reenable_queued(world: World, key: String) -> Nil {
  publish(world)
  curate(world, "enabled")
  assert queued(world) == 1
  let assert Ok(saved) = store.settings(world.database, key)
  let assert Ok(Nil) =
    store.save_settings(
      world.database,
      key,
      Overrides(..saved, curation: Some(False)),
      by: world.person,
    )
  let disabled = rebuild.run(world.context, world.scope, "work", 1)
  let assert Ok(Nil) =
    store.save_settings(world.database, key, saved, by: world.person)
  assert disabled == Ok(rebuild.Done)
  assert support.count(world.sends) == 0
  curate(world, "reenabled")
  curate(world, "still enabled")
  assert queued(world) == 2
  assert rebuild.run(world.context, world.scope, "work", 1) == Ok(rebuild.Done)
  assert support.count(world.sends) == 1
}

pub fn a_rewrite_does_not_apply_when_curation_turns_off_during_the_answer_test() -> Nil {
  use world <- fixture.with_world(fn(database, scope, input) {
    let key = skill_curation.owner_of(scope)
    let assert Ok(saved) = store.settings(database, key)
    let assert Ok(Nil) =
      store.save_settings(
        database,
        key,
        Overrides(..saved, curation: Some(False)),
        by: "test",
      )
    answer(database, scope, input)
  })
  rebuild_pauses_after_answer(world, skill_curation.owner_of(world.scope))
}

pub fn a_rewrite_does_not_apply_when_rebuild_turns_off_during_the_answer_test() -> Nil {
  use world <- fixture.with_world(fn(database, scope, input) {
    let assert Ok(saved) = store.settings(database, "installation")
    let assert Ok(Nil) =
      store.save_settings(
        database,
        "installation",
        Overrides(..saved, rebuild: Some(False)),
        by: "test",
      )
    answer(database, scope, input)
  })
  rebuild_pauses_after_answer(world, "installation")
}

pub fn a_rebuild_uses_a_new_receipt_for_a_changed_target_test() -> Nil {
  use world <- fixture.with_world(fn(database, scope, input) {
    let key = skill_curation.owner_of(scope)
    let assert Ok(saved) = store.settings(database, key)
    let updated = case saved.target_bytes {
      Some(1800) -> Overrides(..saved, every_hours: Some(48))
      _ -> Overrides(..saved, curation: Some(False))
    }
    let assert Ok(Nil) = store.save_settings(database, key, updated, by: "test")
    answer(database, scope, input)
  })
  publish(world)
  let World(database:, scope:, person:, context:, ..) = world
  let key = skill_curation.owner_of(scope)
  assert rebuild.run(context, scope, "work", 1) == Ok(rebuild.Done)
  assert support.count(world.sends) == 1
  let assert Ok(paused) = store.settings(database, key)
  let assert Ok(Nil) =
    store.save_settings(
      database,
      key,
      Overrides(..paused, curation: Some(True), target_bytes: Some(1800)),
      by: person,
    )

  // The new answer pauses the write once more by changing only the interval.
  // Retrying those same model inputs then uses that answer, not a third call.
  assert rebuild.run(context, scope, "work", 1) == Ok(rebuild.Done)
  assert support.count(world.sends) == 1
  assert fixture.in_use(database, scope, "work") == Some(#(1, ["SKILL.md"]))
  assert rebuild.run(context, scope, "work", 1) == Ok(rebuild.Done)
  assert support.count(world.sends) == 0
  assert fixture.in_use(database, scope, "work")
    == Some(#(2, ["SKILL.md", "detail.md"]))
  assert store.failed_rebuilds(database, scope, "work", 1) == Ok(0)
  let assert [completed] = fixture.runs(world)
  assert completed.state == "done"
}

fn rebuild_pauses_after_answer(world: World, key: String) -> Nil {
  publish(world)
  curate(world, "enabled")
  let assert Ok(saved) = store.settings(world.database, key)
  let outcome = rebuild.run(world.context, world.scope, "work", 1)
  let assert Ok(Nil) =
    store.save_settings(world.database, key, saved, by: world.person)
  assert outcome == Ok(rebuild.Done)
  assert support.count(world.sends) == 1
  assert fixture.in_use(world.database, world.scope, "work")
    == Some(#(1, ["SKILL.md"]))
  assert list.all(fixture.runs(world), fn(run) {
    run.state != "done" && run.state != "proposed" && run.state != "failed"
  })
  assert store.failed_rebuilds(world.database, world.scope, "work", 1) == Ok(0)
  curate(world, "reenabled")
  curate(world, "still enabled")
  assert queued(world) == 2
  assert rebuild.run(world.context, world.scope, "work", 1) == Ok(rebuild.Done)
  assert support.count(world.sends) == 0
  assert fixture.in_use(world.database, world.scope, "work")
    == Some(#(2, ["SKILL.md", "detail.md"]))
}
