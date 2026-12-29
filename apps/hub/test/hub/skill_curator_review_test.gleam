//// Human review and activation recheck pending team merges.

import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/time/timestamp
import hub/curator/merge
import hub/curator/settle
import hub/skill_curator_merge_support.{type World, World} as fixture
import hub/skills
import registry
import skill_curation.{Change}
import skill_curator
import skill_hub

pub fn publishing_a_pending_team_merge_rechecks_policy_test() -> Nil {
  use world <- fixture.with_team(fn(_, _, input) { fixture.similar(input) })
  let World(context:, person:, scope:, ..) = world
  let target = skills.Address(scope, "a")
  let reviewed = pending(world)
  sharing(world, skill_hub.given, 0)
  assert skills.change(context, person, target, 2, "stale", registry.Publish)
    == Error(skills.Skill(skill_hub.Refused(registry.TextChanged)))
  assert publish(world, target, reviewed) == Error(skills.MergeChanged)
  assert version(world, 2).state == registry.InReview
  sharing(world, skill_hub.not_given, 1)
  assert publish(world, target, reviewed) == Ok(registry.Done)
  assert version(world, 2).state == registry.Published
}

pub fn first_use_of_a_published_team_merge_rechecks_policy_test() -> Nil {
  use world <- fixture.with_team(fn(_, _, input) { fixture.similar(input) })
  let World(context:, person:, scope:, ..) = world
  let target = skills.Address(scope, "a")
  let reviewed = pending(world)
  assert publish(world, target, reviewed) == Ok(registry.Done)
  let assert Ok(identity) =
    registry.resource_id(
      context.database,
      [scope],
      registry.Record(scope, registry.Skill, "a"),
    )
  let resource = Some(int.to_string(identity))
  sharing(world, skill_hub.given, 0)
  assert skills.put_to_use(context, person, target, 2, 0, None)
    == Error(skills.Skill(skill_hub.Refused(registry.LabelMoved)))
  assert skills.put_to_use(context, person, target, 2, 1, Some("0"))
    == Error(skills.Skill(skill_hub.Refused(registry.LabelMoved)))
  assert skills.put_to_use(context, person, target, 2, 1, resource)
    == Error(skills.MergeChanged)
  let assert Ok(history) = skills.history(context, target)
  assert skills.current(history) == Some(1)
  assert skills.moves(history) == 1
  assert version(world, 2).state == registry.Published
  sharing(world, skill_hub.not_given, 1)
  assert skills.put_to_use(context, person, target, 2, 1, resource)
    == Ok(registry.Done)
  assert skills.put_to_use(context, person, target, 2, 1, resource)
    == Ok(registry.Repeated)
  assert skills.put_to_use(context, person, target, 1, 2, None)
    == Ok(registry.Done)
  sharing(world, skill_hub.given, 2)
  assert skills.put_to_use(context, person, target, 2, 3, None)
    == Ok(registry.Done)
}

pub fn an_edited_or_archived_source_leaves_the_merge_in_review_test() -> Nil {
  use world <- fixture.with_team(fn(_, _, input) { fixture.similar(input) })
  let World(context:, person:, scope:, ..) = world
  let reviewed = pending(world)
  let source = skills.Address(scope, "b")
  let target = skills.Address(scope, "a")
  archive_source(world, True)
  assert skills.change(
      context,
      person,
      target,
      2,
      reviewed.sha256,
      registry.Publish,
    )
    == Error(skills.MergeChanged)
  archive_source(world, False)
  let assert Ok(registry.Done) =
    skills.save(
      context,
      person,
      source,
      2,
      [skill_hub.File("SKILL.md", fixture.skill_md("b", "A revised sample."))],
      None,
    )
  let assert Ok(source_history) = skills.history(context, source)
  let assert Ok(draft) =
    list.find(source_history.versions, fn(version) { version.number == 2 })
  assert skills.change(
      context,
      person,
      source,
      2,
      draft.sha256,
      registry.Submit,
    )
    == Ok(registry.Done)
  assert skills.change(
      context,
      person,
      source,
      2,
      draft.sha256,
      registry.Publish,
    )
    == Ok(registry.Done)
  assert skills.put_to_use(context, person, source, 2, 1, None)
    == Ok(registry.Done)
  assert skills.change(
      context,
      person,
      target,
      2,
      reviewed.sha256,
      registry.Publish,
    )
    == Error(skills.MergeChanged)
  assert version(world, 2).state == registry.InReview
}

pub fn stale_published_merge_is_closed_and_never_activated_test() -> Nil {
  stale_published_merge(fn(world) {
    let World(database:, context:, scope:, person:, ..) = world
    fixture.publish(
      database,
      scope,
      "b",
      2,
      fixture.skill_md("b", "A revised sample."),
      person,
    )
    fn() {
      let source = skills.Address(scope, "b")
      assert skills.put_to_use(context, person, source, 1, 2, None)
        == Ok(registry.Done)
    }
  })
}

pub fn an_ineligible_published_merge_releases_the_queue_test() -> Nil {
  stale_published_merge(fn(world) {
    sharing(world, skill_hub.given, 0)
    fn() { sharing(world, skill_hub.not_given, 1) }
  })
}

pub fn an_archived_source_of_a_published_merge_releases_the_queue_test() -> Nil {
  stale_published_merge(fn(world) {
    archive_source(world, True)
    fn() { archive_source(world, False) }
  })
}

fn stale_published_merge(invalidate: fn(World) -> fn() -> Nil) -> Nil {
  let next_group = process.new_subject()
  let next_rewrite = process.new_subject()
  use world <- fixture.with_team(fn(_, _, input) {
    case fixture.is_grouping(input) {
      True ->
        case process.receive(next_group, within: 0) {
          Ok(Nil) -> "{\"groups\":[{\"into\":\"c\",\"names\":[\"d\"]}]}"
          Error(Nil) -> fixture.groups
        }
      False ->
        case process.receive(next_rewrite, within: 0) {
          Ok(Nil) ->
            fixture.rewritten([
              #(
                "SKILL.md",
                fixture.skill_md(
                  "c",
                  fixture.lesson <> "\nConfirm the total.\n",
                ),
              ),
            ])
          Error(Nil) -> fixture.similar(input)
        }
    }
  })
  let World(database:, context:, scope:, person:, ..) = world
  let target = skills.Address(scope, "a")
  let reviewed = pending(world)
  assert publish(world, target, reviewed) == Ok(registry.Done)
  let restore = invalidate(world)
  assert settle.run(context, scope, timestamp.system_time()) == Ok(Nil)
  let assert [stale] = fixture.runs(world)
  assert stale.state == "failed"
  assert stale.report.error == Some("stale_merge_basis")
  assert stale.changes
    == [
      Change("a", Some(1), Some(2), False),
      Change("b", Some(1), None, False),
    ]

  fixture.publish(
    database,
    scope,
    "c",
    1,
    fixture.skill_md("c", fixture.lesson),
    person,
  )
  fixture.publish(
    database,
    scope,
    "d",
    1,
    fixture.skill_md("d", "Confirm the total."),
    person,
  )
  process.send(next_group, Nil)
  process.send(next_rewrite, Nil)
  assert merge.run(context, scope, "next") == Ok(Nil)
  let assert [next, _] = fixture.runs(world)
  assert next.state == "proposed"
  assert next.changes
    == [
      Change("c", Some(1), Some(2), False),
      Change("d", Some(1), None, False),
    ]

  restore()
  assert skills.put_to_use(context, person, target, 2, 1, None)
    == Error(skills.MergeChanged)
  let assert Ok(history) = skills.history(context, target)
  assert skills.current(history) == Some(1)
  assert skills.moves(history) == 1
  assert version(world, 2).state == registry.Published
  assert skill_curator.archived(database, [scope]) == Ok([])
}

pub fn a_rolled_back_team_merge_does_not_archive_sources_test() -> Nil {
  use world <- fixture.with_team(fn(_, _, input) { fixture.similar(input) })
  let World(database:, context:, scope:, person:, ..) = world
  let target = skills.Address(scope, "a")
  let reviewed = pending(world)
  assert publish(world, target, reviewed) == Ok(registry.Done)
  assert skills.put_to_use(context, person, target, 2, 1, None)
    == Ok(registry.Done)
  assert skills.put_to_use(context, person, target, 1, 2, None)
    == Ok(registry.Done)
  assert settle.run(context, scope, timestamp.system_time()) == Ok(Nil)
  assert skill_curator.archived(database, [scope]) == Ok([])
  let assert [run] = fixture.runs(world)
  assert run.state == "done"
  assert run.changes
    == [
      Change("a", Some(1), Some(2), False),
      Change("b", Some(1), None, False),
    ]
}

pub fn a_preview_label_does_not_settle_a_team_merge_test() -> Nil {
  use world <- fixture.with_team(fn(_, _, input) { fixture.similar(input) })
  let World(database:, context:, scope:, person:, ..) = world
  let reviewed = pending(world)
  assert skills.change(
      context,
      person,
      skills.Address(scope, "a"),
      2,
      reviewed.sha256,
      registry.Publish,
    )
    == Ok(registry.Done)
  assert registry.move_label(
      registry.postgres(database),
      scopes: [scope],
      record: registry.Record(scope, registry.Skill, "a"),
      label: "preview",
      version: 2,
      seen: 0,
      person:,
    )
    == Ok(registry.Done)
  assert settle.run(context, scope, timestamp.system_time()) == Ok(Nil)
  assert skill_curator.archived(database, [scope]) == Ok([])
  let assert [run] = fixture.runs(world)
  assert run.state == "proposed"
}

pub fn settlement_checks_the_accepted_participants_test() -> Nil {
  use world <- fixture.with_team(fn(_, _, _) { "" })
  let World(database:, context:, scope:, person:, ..) = world
  fixture.two(database, scope, person)
  fixture.publish(
    database,
    scope,
    "c",
    1,
    fixture.skill_md("c", "A sample row."),
    person,
  )
  fixture.publish(
    database,
    scope,
    "a",
    2,
    fixture.skill_md("a", "An accepted sample."),
    person,
  )
  let changes = [
    Change("a", Some(1), Some(2), False),
    Change("b", Some(1), None, False),
  ]
  let assert Ok(True) =
    skill_curator.start_run(
      database,
      "fixture/" <> scope,
      scope,
      "merge",
      ["a", "c"],
      [],
      "test",
    )
  let assert Ok(True) =
    skill_curator.finish_run(
      database,
      "fixture/" <> scope,
      from: "running",
      to: "proposed",
      report: skill_curation.empty_report,
      changes:,
    )
  sharing(world, skill_hub.given, 0)

  assert settle.run(context, scope, timestamp.system_time()) == Ok(Nil)
  assert skill_curator.archived(database, [scope]) == Ok([])
  let assert [run] = fixture.runs(world)
  assert run.state == "done"
  assert run.changes == changes
}

fn publish(
  world: World,
  target: skills.Address,
  version: registry.Version,
) -> Result(registry.Outcome, skills.Stop) {
  skills.change(
    world.context,
    world.person,
    target,
    version.number,
    version.sha256,
    registry.Publish,
  )
}

fn pending(world: World) -> registry.Version {
  fixture.two(world.database, world.scope, world.person)
  assert merge.run(world.context, world.scope, "review") == Ok(Nil)
  let reviewed = version(world, 2)
  assert reviewed.state == registry.InReview
  reviewed
}

fn version(world: World, number: Int) -> registry.Version {
  let assert Ok(history) =
    skills.history(world.context, skills.Address(world.scope, "a"))
  let assert Ok(found) =
    list.find(history.versions, fn(version) { version.number == number })
  found
}

fn archive_source(world: World, archived: Bool) -> Nil {
  let assert Ok(True) =
    skill_curator.archive(
      world.database,
      world.scope,
      "b",
      archived:,
      run: None,
      by: world.person,
    )
  Nil
}

fn sharing(world: World, grant: skill_hub.Grant, seen: Int) -> Nil {
  let assert Ok(registry.Done) =
    skills.share(
      world.context,
      world.person,
      skills.Address(world.scope, "b"),
      "company",
      grant,
      seen,
    )
  Nil
}
