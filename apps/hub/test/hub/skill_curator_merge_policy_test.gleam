//// The curator proposes a manual merge when access or agent references differ.

import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import gleam/time/timestamp
import hub/agent_support
import hub/company_people
import hub/curator/merge
import hub/curator/owner
import hub/curator/settle
import hub/skill_curator_merge_support.{type World, World} as fixture
import hub/skills
import hub/support
import pog
import registry
import skill_curation.{Change}
import skill_curator
import skill_hub
import storage

fn grouping_only(_: pog.Connection, _: String, input: String) -> String {
  case fixture.is_grouping(input) {
    True -> fixture.groups
    False -> ""
  }
}

fn assert_manual_merge(world: World) -> Nil {
  let assert [run] = fixture.runs(world)
  assert run.state == "proposed"
  assert run.kind == "merge"
  assert run.skills == ["a", "b"]
  assert run.changes
    == [
      Change("a", Some(1), None, False),
      Change("b", Some(1), None, False),
    ]
  assert run.report == skill_curation.empty_report
  assert_sources_unchanged(world)
}

fn assert_sources_unchanged(world: World) -> Nil {
  let World(database:, context:, scope:, ..) = world
  assert skill_curator.archived(database, [scope]) == Ok([])
  list.each(["a", "b"], fn(name) {
    let assert Ok(history) =
      skills.history(context, skills.Address(scope, name))
    assert list.map(history.versions, fn(version) { version.number }) == [1]
    assert skills.current(history) == Some(1)
  })
}

fn assert_grouping_only(world: World) -> Nil {
  let assert Ok(request) = process.receive(world.sends, within: 0)
  assert fixture.is_grouping(request)
  assert support.count(world.sends) == 0
}

fn access(
  database: pog.Connection,
  scope: String,
  name: String,
  recipient: String,
  grant: skill_hub.Grant,
  seen: Int,
  person: String,
) -> Nil {
  let assert Ok(registry.Done) =
    skill_hub.change_access(
      skill_hub.postgres(database),
      scopes: [scope],
      scope:,
      name:,
      with: recipient,
      grant:,
      seen:,
      person:,
    )
  Nil
}

pub fn distinct_grants_require_a_manual_merge_proposal_test() -> Nil {
  use world <- fixture.with_world(grouping_only)
  let World(database:, context:, scope:, person:, ..) = world
  fixture.two(database, scope, person)
  let reader = company_people.someone(database, "Reader").id
  let assert Ok(registry.Done) =
    skills.share(
      context,
      person,
      skills.Address(scope, "b"),
      "personal/" <> reader,
      skill_hub.given,
      0,
    )
  assert merge.run(context, scope, "p1") == Ok(Nil)
  assert_manual_merge(world)
  assert_grouping_only(world)
}

pub fn a_source_named_by_an_agent_requires_a_manual_merge_proposal_test() -> Nil {
  use world <- fixture.with_world(grouping_only)
  let World(database:, context:, scope:, person:, ..) = world
  fixture.two(database, scope, person)
  agent_support.publish(
    database,
    scope,
    "table-reader",
    1,
    "skills: [" <> scope <> "/b]\n",
    "Describe the sample table.",
  )
  assert merge.run(context, scope, "p1") == Ok(Nil)
  assert_manual_merge(world)
  assert_grouping_only(world)
}

pub fn an_old_published_agent_of_another_owner_still_protects_its_source_test() -> Nil {
  use world <- fixture.with_world(grouping_only)
  let World(database:, context:, scope:, person:, ..) = world
  fixture.two(database, scope, person)
  let other = "personal/" <> company_people.someone(database, "Writer").id
  agent_support.publish(
    database,
    other,
    "reader",
    1,
    "skills: [" <> scope <> "/b]\n",
    "Describe the sample table.",
  )
  agent_support.publish(
    database,
    other,
    "reader",
    2,
    "",
    "Describe the sample table.",
  )
  assert merge.run(context, scope, "p1") == Ok(Nil)
  assert_manual_merge(world)
  assert_grouping_only(world)
}

fn late_answer(
  database: pog.Connection,
  scope: String,
  input: String,
) -> String {
  case fixture.is_grouping(input) {
    True -> fixture.groups
    False -> {
      access(database, scope, "b", "company", skill_hub.given, 0, "test")
      fixture.similar(input)
    }
  }
}

pub fn a_personal_merge_rechecks_grants_after_the_model_answers_test() -> Nil {
  use world <- fixture.with_world(late_answer)
  let World(database:, context:, scope:, person:, sends:) = world
  fixture.two(database, scope, person)
  assert merge.run(context, scope, "p1") == Ok(Nil)
  assert_manual_merge(world)
  assert support.count(sends) == 2
}

pub fn a_team_merge_rechecks_grants_before_writing_a_review_test() -> Nil {
  use world <- fixture.with_team(late_answer)
  let World(database:, context:, scope:, person:, sends:) = world
  fixture.two(database, scope, person)
  assert merge.run(context, scope, "p1") == Ok(Nil)
  assert_manual_merge(world)
  assert support.count(sends) == 2
}

pub fn a_busy_grant_writer_leaves_the_merge_retryable_test() -> Nil {
  let locked = process.new_subject()
  let release_grant = process.new_subject()
  let finished = process.new_subject()
  use world <- fixture.with_world(fn(_, scope, input) {
    case fixture.is_grouping(input) {
      True -> fixture.groups
      False -> {
        let _ =
          process.spawn(fn() {
            use database <- support.with_database
            let outcome =
              storage.transaction(database, fn(failure) { failure }, fn(tx) {
                let release = process.new_subject()
                access(tx, scope, "b", "company", skill_hub.given, 0, "test")
                process.send(locked, release)
                let assert Ok(Nil) = process.receive(release, within: 3000)
                Error(storage.Unavailable)
              })
            process.send(finished, outcome)
          })
        let assert Ok(release) = process.receive(locked, within: 3000)
        process.send(release_grant, release)
        fixture.similar(input)
      }
    }
  })
  let World(database:, context:, scope:, person:, sends:) = world
  fixture.two(database, scope, person)
  let outcome = merge.run(context, scope, "p1")
  let assert Ok(release) = process.receive(release_grant, within: 0)
  process.send(release, Nil)
  assert process.receive(finished, within: 3000)
    == Ok(Error(storage.Unavailable))
  assert outcome == Error(owner.Stored(storage.Unavailable))
  let assert [run] = fixture.runs(world)
  assert run.state == "running"
  assert_sources_unchanged(world)
  assert merge.run(context, scope, "p1") == Ok(Nil)
  assert fixture.in_use(database, scope, "a") == Some(#(2, ["SKILL.md"]))
  assert fixture.in_use(database, scope, "b") == None
  assert support.count(sends) == 2
}

pub fn team_settlement_keeps_sources_if_grants_changed_test() -> Nil {
  use world <- fixture.with_team(fn(_, _, input) { fixture.similar(input) })
  let World(database:, context:, scope:, person:, ..) = world
  fixture.two(database, scope, person)
  assert merge.run(context, scope, "p1") == Ok(Nil)
  fixture.review(database, scope, "a", 2, [registry.Publish])
  fixture.use_version(database, scope, "a", 2, 1, person)
  access(database, scope, "b", "company", skill_hub.given, 0, person)
  assert settle.run(context, scope, timestamp.system_time()) == Ok(Nil)
  assert fixture.in_use(database, scope, "a") == Some(#(2, ["SKILL.md"]))
  assert fixture.in_use(database, scope, "b") == Some(#(1, ["SKILL.md"]))
  assert skill_curator.archived(database, [scope]) == Ok([])
  let assert [run] = fixture.runs(world)
  assert run.state == "done"
  assert run.changes
    == [Change("a", Some(1), Some(2), False), Change("b", Some(1), None, False)]
}

pub fn a_manual_group_can_merge_when_effective_grants_match_test() -> Nil {
  use world <- fixture.with_world(fn(_, _, input) { fixture.similar(input) })
  let World(database:, context:, scope:, person:, sends:) = world
  fixture.two(database, scope, person)
  access(database, scope, "a", "company", skill_hub.given, 0, person)
  access(database, scope, "a", "company", skill_hub.not_given, 1, person)
  access(database, scope, "a", "company", skill_hub.given, 2, person)
  assert merge.run(context, scope, "p1") == Ok(Nil)
  assert_manual_merge(world)
  assert_grouping_only(world)
  assert merge.run(context, scope, "p2") == Ok(Nil)
  assert_manual_merge(world)
  assert support.count(sends) == 0
  access(database, scope, "b", "company", skill_hub.given, 0, person)
  assert merge.run(context, scope, "p3") == Ok(Nil)
  assert fixture.in_use(database, scope, "a") == Some(#(2, ["SKILL.md"]))
  assert fixture.in_use(database, scope, "b") == None
  assert list.map(fixture.runs(world), fn(run) { run.state })
    == ["done", "proposed"]
  let assert Ok(request) = process.receive(sends, within: 0)
  assert !fixture.is_grouping(request)
  assert support.count(sends) == 0
}

pub fn a_manual_proposal_does_not_block_another_group_test() -> Nil {
  use world <- fixture.with_world(fn(_, _, input) {
    case fixture.is_grouping(input) {
      True ->
        "{\"groups\":[{\"into\":\"a\",\"names\":[\"b\"]},{\"into\":\"a\",\"names\":[\"c\",\"b\"]}]}"
      False -> ""
    }
  })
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
  access(database, scope, "b", "company", skill_hub.given, 0, person)
  assert merge.run(context, scope, "p1") == Ok(Nil)
  assert_manual_merge(world)
  assert_grouping_only(world)
  assert merge.run(context, scope, "p2") == Ok(Nil)
  assert support.count(world.sends) == 0
  let assert [second, first] = fixture.runs(world)
  assert first.skills == ["a", "b"]
  assert second.skills == ["a", "c", "b"]
  assert second.state == "proposed"
  assert second.report == skill_curation.empty_report
}
