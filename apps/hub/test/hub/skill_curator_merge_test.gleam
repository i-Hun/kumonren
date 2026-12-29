//// The curator merges similar skills and archives unused ones, on PostgreSQL
//// with a fake model.

import audit
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleam/time/duration
import gleam/time/timestamp
import hub/context
import hub/curator/merge
import hub/curator/retire
import hub/curator/settle
import hub/curator/undo
import hub/erase
import hub/maintenance
import hub/restore
import hub/retention_setting
import hub/skill_curator_merge_support.{type World, World} as fixture
import hub/support
import models
import people
import pog
import registry
import sessions
import skill_curation.{Change}
import skill_curator as curation_store
import skill_hub

pub fn similar_skills_are_merged_and_one_undo_restores_them_test() -> Nil {
  use world <- fixture.with_world(fn(_, _, input) { fixture.similar(input) })
  let World(database:, context:, scope:, person:, ..) = world
  fixture.two(database, scope, person)
  assert merge.run(context, scope, "p1") == Ok(Nil)
  assert fixture.in_use(database, scope, "a") == Some(#(2, ["SKILL.md"]))
  assert fixture.in_use(database, scope, "b") == None
  let assert Ok([archived]) = curation_store.archived(database, [scope])
  assert archived.name == "b"
  let assert [run] = fixture.runs(world)
  assert run.kind == "merge"
  assert run.skills == ["a", "b"]
  assert undo.run(context, run, person) == Ok(Nil)
  assert fixture.in_use(database, scope, "a") == Some(#(1, ["SKILL.md"]))
  assert fixture.in_use(database, scope, "b") == Some(#(1, ["SKILL.md"]))
}

pub fn an_undo_after_an_edit_is_refused_test() -> Nil {
  use world <- fixture.with_world(fn(_, _, input) { fixture.similar(input) })
  let World(database:, context:, scope:, person:, ..) = world
  fixture.two(database, scope, person)
  assert merge.run(context, scope, "p1") == Ok(Nil)
  let store = skill_hub.postgres(database)
  let assert Ok(_) =
    skill_hub.save_draft(
      store,
      scopes: [scope],
      scope:,
      name: "a",
      version: 3,
      files: [skill_hub.File("SKILL.md", fixture.skill_md("a", "Edited.\n"))],
      seen: None,
      person:,
    )
  fixture.review(database, scope, "a", 3, [registry.Submit, registry.Publish])
  fixture.use_version(database, scope, "a", 3, 2, person)
  let assert [run] = fixture.runs(world)
  assert undo.run(context, run, person) == Error(undo.Edited("a"))
  // Nothing of it was undone.
  assert fixture.in_use(database, scope, "b") == None
}

pub fn team_skills_are_merged_only_after_review_test() -> Nil {
  use world <- fixture.with_team(fn(_, _, input) { fixture.similar(input) })
  let World(database:, context:, scope:, person:, ..) = world
  fixture.two(database, scope, person)
  assert merge.run(context, scope, "p1") == Ok(Nil)
  assert settle.run(context, scope, timestamp.system_time()) == Ok(Nil)
  assert fixture.in_use(database, scope, "a") == Some(#(1, ["SKILL.md"]))
  assert fixture.in_use(database, scope, "b") == Some(#(1, ["SKILL.md"]))
  fixture.review(database, scope, "a", 2, [registry.Publish])
  assert settle.run(context, scope, timestamp.system_time()) == Ok(Nil)
  assert fixture.in_use(database, scope, "b") == Some(#(1, ["SKILL.md"]))
  fixture.use_version(database, scope, "a", 2, 1, person)
  assert settle.run(context, scope, timestamp.system_time()) == Ok(Nil)
  assert fixture.in_use(database, scope, "b") == None
  let assert [run] = fixture.runs(world)
  assert run.state == "done"
  assert run.changes
    == [
      Change("a", Some(1), Some(2), False),
      Change("b", Some(1), None, True),
    ]
}

pub fn skills_that_nobody_uses_are_archived_test() -> Nil {
  use world <- fixture.with_world(fn(_, _, _) { "" })
  let World(database:, context:, scope:, person:, ..) = world
  fixture.two(database, scope, person)
  let assert Ok(Nil) =
    curation_store.exclude(database, scope, "b", True, by: person)
  let later = fn(days) {
    timestamp.add(timestamp.system_time(), duration.seconds(days * 86_400))
  }
  assert retire.run(context, scope, "p1", later(40)) == Ok(Nil)
  assert fixture.runs(world) == []
  let assert Ok(found) = retire.ages(context, scope, later(40))
  assert list.map(found, fn(one) { one.1 }) == [retire.Stale]
  assert retire.run(context, scope, "p2", later(100)) == Ok(Nil)
  assert fixture.in_use(database, scope, "a") == None
  assert fixture.in_use(database, scope, "b") == Some(#(1, ["SKILL.md"]))
  let assert [run] = fixture.runs(world)
  assert run.kind == "archive"
  assert undo.run(context, run, person) == Ok(Nil)
  assert fixture.in_use(database, scope, "a") == Some(#(1, ["SKILL.md"]))
}

pub fn an_old_undo_cannot_restore_a_later_archive_test() -> Nil {
  use world <- fixture.with_world(fn(_, _, _) { "" })
  let World(database:, context:, scope:, person:, ..) = world
  let publish = fn(version, text) {
    fixture.publish(
      database,
      scope,
      "a",
      version,
      fixture.skill_md("a", text),
      person,
    )
  }
  let archive = fn(pass) {
    let later =
      timestamp.add(timestamp.system_time(), duration.seconds(100 * 86_400))
    assert retire.run(context, scope, pass, later) == Ok(Nil)
    let assert [done] =
      list.filter(fixture.runs(world), fn(run) { run.state == "done" })
    done
  }

  publish(1, "First.\n")
  let first = archive("first")
  assert undo.run(context, first, person) == Ok(Nil)
  assert undo.run(context, first, person) == Error(undo.NotDone)

  let again = archive("again")
  assert undo.run(context, first, person) == Error(undo.NotDone)
  assert fixture.in_use(database, scope, "a") == None
  assert undo.run(context, again, person) == Ok(Nil)

  publish(2, "New edit.\n")
  let edited = archive("edited")
  let stale = undo.run(context, first, person)
  assert stale == Error(undo.NotDone) || stale == Error(undo.Edited("a"))
  assert fixture.in_use(database, scope, "a") == None
  assert undo.run(context, edited, person) == Ok(Nil)
  assert fixture.in_use(database, scope, "a") == Some(#(2, ["SKILL.md"]))
}

pub fn a_rejected_merge_is_not_proposed_again_test() -> Nil {
  use world <- fixture.with_team(fn(_, _, input) { fixture.similar(input) })
  let World(database:, context:, scope:, person:, sends:) = world
  fixture.two(database, scope, person)
  assert merge.run(context, scope, "p1") == Ok(Nil)
  fixture.review(database, scope, "a", 2, [registry.Reject])
  assert settle.run(context, scope, timestamp.system_time()) == Ok(Nil)
  assert support.count(sends) == 2
  assert merge.run(context, scope, "p2") == Ok(Nil)
  assert support.count(sends) == 0
  let assert Ok([rejected]) = curation_store.runs(database, [scope], 10)
  assert rejected.state == "failed"
}

pub fn a_run_that_a_stopped_hub_left_is_closed_test() -> Nil {
  use world <- fixture.with_world(fn(_, _, _) { "" })
  let World(database:, context:, scope:, ..) = world
  let id = support.fresh("run")
  let assert Ok(True) =
    curation_store.start_run(database, id, scope, "rebuild", ["a"], [], "")
  let now = timestamp.system_time()
  assert settle.run(context, scope, now) == Ok(Nil)
  let assert [open] = fixture.runs(world)
  assert open.state == "running"
  let later = timestamp.add(now, duration.seconds(3 * 3600))
  assert settle.run(context, scope, later) == Ok(Nil)
  let assert [closed] = fixture.runs(world)
  assert closed.state == "failed"
}

pub fn a_merge_that_keeps_failing_is_not_paid_for_without_end_test() -> Nil {
  use world <- fixture.with_world(fn(_, _, input) {
    case string.contains(input, "You find skills") {
      True -> fixture.groups
      False ->
        fixture.rewritten([#("SKILL.md", fixture.skill_md("a", "# Work\n"))])
    }
  })
  let World(database:, context:, scope:, person:, sends:) = world
  fixture.two(database, scope, person)
  list.each(["p1", "p2", "p3"], fn(pass) {
    let assert Ok(Nil) = merge.run(context, scope, pass)
  })
  // One grouping question and three rewrite attempts.
  assert support.count(sends) == 4
  assert merge.run(context, scope, "p4") == Ok(Nil)
  assert support.count(sends) == 0
  assert list.map(fixture.runs(world), fn(run) { run.state })
    == ["failed", "failed", "failed"]
}

pub fn a_merge_that_was_undone_is_not_made_again_test() -> Nil {
  use world <- fixture.with_world(fn(_, _, input) { fixture.similar(input) })
  let World(database:, context:, scope:, person:, ..) = world
  fixture.two(database, scope, person)
  assert merge.run(context, scope, "p1") == Ok(Nil)
  let assert [run] = fixture.runs(world)
  assert undo.run(context, run, person) == Ok(Nil)
  assert merge.run(context, scope, "p2") == Ok(Nil)
  assert fixture.in_use(database, scope, "b") == Some(#(1, ["SKILL.md"]))
  assert list.length(fixture.runs(world)) == 1
}

fn saved_answers(database: pog.Connection) -> Int {
  let assert Ok(pog.Returned(rows: [count], ..)) =
    pog.query(
      "select count(*) from models.answer a where a::text like '%' || $1 || '%'",
    )
    |> pog.parameter(pog.text(fixture.lesson))
    |> pog.returning(decode.at([0], decode.int))
    |> pog.execute(database)
  count
}

pub fn erasing_a_person_deletes_the_answers_of_the_curator_test() -> Nil {
  use world <- fixture.with_world(fn(_, _, input) { fixture.similar(input) })
  let World(database:, context:, scope:, person:, ..) = world
  fixture.two(database, scope, person)
  let others = saved_answers(database)
  assert merge.run(context, scope, "p1") == Ok(Nil)
  assert saved_answers(database) > others
  let turns = sessions.postgres_turns(database)
  let assert Ok(_) =
    erase.person(database, turns, person, by: audit.Installation)
  assert saved_answers(database) == others
}

/// The first answer is lost while the person is erased: nothing asks again for
/// them, and nothing pays.
pub fn a_lost_request_is_not_repeated_for_an_erased_person_test() -> Nil {
  use world <- fixture.with_world(fn(_, _, _) { "" })
  let World(database:, scope:, person:, sends:, ..) = world
  fixture.two(database, scope, person)
  let provider =
    models.provider(fn(_) {
      process.send(sends, "asked")
      let turns = sessions.postgres_turns(database)
      let assert Ok(_) =
        erase.person(database, turns, person, by: audit.Installation)
      Error(models.Interrupted(models.Lost("timeout")))
    })
  let context = context.Context(..world.context, provider: Some(provider))
  let assert Error(_) = merge.run(context, scope, "p1")
  assert support.count(sends) == 1
}

/// The record of the request stays, but no work may go on for the person.
pub fn a_lost_request_is_not_repeated_for_a_disabled_person_test() -> Nil {
  use world <- fixture.with_world(fn(_, _, _) { "" })
  let World(database:, scope:, person:, sends:, ..) = world
  fixture.two(database, scope, person)
  let provider =
    models.provider(fn(_) {
      process.send(sends, "asked")
      let assert Ok(_) =
        people.disable(
          people.postgres(database),
          person,
          by: audit.Installation,
        )
      Error(models.Interrupted(models.Lost("timeout")))
    })
  let context = context.Context(..world.context, provider: Some(provider))
  let assert Error(_) = merge.run(context, scope, "p1")
  assert support.count(sends) == 1
}

pub fn a_lost_request_is_repeated_for_a_person_who_stays_test() -> Nil {
  use world <- fixture.with_world(fn(_, _, _) { "" })
  let World(database:, scope:, person:, sends:, ..) = world
  fixture.two(database, scope, person)
  let provider =
    models.provider(fn(_) {
      process.send(sends, "asked")
      Error(models.Interrupted(models.Lost("timeout")))
    })
  let context = context.Context(..world.context, provider: Some(provider))
  let assert Error(_) = merge.run(context, scope, "p1")
  assert support.count(sends) == 3
}

fn retain(world: World, days: Int) -> Nil {
  let retention = retention_setting.Retention(Some(days), None)
  let assert Ok(task) =
    list.find(maintenance.tasks(retention), fn(task) {
      task.name == "maintenance_retention"
    })
  let assert Ok(_) = task.run(world.database, world.context.bucket)
  Nil
}

pub fn old_answers_of_the_curator_go_with_the_retention_period_test() -> Nil {
  use world <- fixture.with_world(fn(_, _, input) { fixture.similar(input) })
  let World(database:, context:, scope:, person:, ..) = world
  fixture.two(database, scope, person)
  // What another run has left goes first.
  retain(world, 800)
  let others = saved_answers(database)
  assert merge.run(context, scope, "p1") == Ok(Nil)
  let kept = saved_answers(database)
  assert kept > others
  retain(world, 800)
  assert saved_answers(database) == kept
  let assert Ok(_) =
    pog.query(
      "update usage.model_operation set created_at = now() - interval '900 days'
       where scope = $1",
    )
    |> pog.parameter(pog.text("curator/" <> person))
    |> pog.execute(database)
  retain(world, 800)
  assert saved_answers(database) == others
  // They are answers, not conversations: nothing is told to a later restore.
  let assert Ok(rights) = restore.rights_now(database)
  assert !string.contains(rights, "merge-groups")
}
