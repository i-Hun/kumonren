//// Each tick reconsiders the current skills without buying the same grouping answer.

import audit
import gleam/erlang/process
import gleam/json
import gleam/option.{None, Some}
import gleam/string
import hub/context.{type Context, Context}
import hub/curator/merge
import hub/curator/owner
import hub/erase
import hub/skill_curator_merge_support.{World} as fixture
import hub/support
import models
import registry
import sessions
import skill_hub
import usage_requests

const no_groups = "{\"groups\":[]}"

pub fn a_negative_verdict_is_reused_across_passes_test() -> Nil {
  use world <- fixture.with_world(fn(_, _, _) { no_groups })
  let World(database:, context:, scope:, person:, sends:) = world
  fixture.two(database, scope, person)
  assert merge.run(context, scope, "first") == Ok(Nil)
  assert support.count(sends) == 1
  let later = support.hub(database, context.provider)
  assert merge.run(later, scope, "second") == Ok(Nil)
  assert support.count(sends) == 0
  fixture.publish(
    database,
    scope,
    "a",
    2,
    fixture.skill_md("a", "New instructions, same description."),
    person,
  )
  assert merge.run(later, scope, "third") == Ok(Nil)
  assert support.count(sends) == 0
  assert fixture.runs(world) == []
}

pub fn a_positive_verdict_is_reused_when_a_group_becomes_ready_test() -> Nil {
  use world <- fixture.with_world(fn(_, _, input) { fixture.similar(input) })
  let World(database:, context:, scope:, person:, sends:) = world
  fixture.two(database, scope, person)
  let assert Ok(_) =
    skill_hub.save_draft(
      skill_hub.postgres(database),
      scopes: [scope],
      scope:,
      name: "b",
      version: 2,
      files: [skill_hub.File("SKILL.md", fixture.skill_md("b", "Draft."))],
      seen: None,
      person:,
    )
  assert merge.run(context, scope, "first") == Ok(Nil)
  assert support.count(sends) == 1
  assert fixture.runs(world) == []
  fixture.review(database, scope, "b", 2, [registry.Submit, registry.Reject])
  assert merge.run(context, scope, "second") == Ok(Nil)
  let assert Ok(request) = process.receive(sends, within: 0)
  assert !fixture.is_grouping(request)
  assert support.count(sends) == 0
  assert fixture.in_use(database, scope, "a") == Some(#(2, ["SKILL.md"]))
  assert fixture.in_use(database, scope, "b") == None
}

pub fn a_changed_description_gets_a_fresh_question_test() -> Nil {
  let description = "Counts samples."
  use world <- fixture.with_world(fn(_, _, _) { no_groups })
  let World(database:, context:, scope:, person:, sends:) = world
  fixture.two(database, scope, person)
  assert merge.run(context, scope, "first") == Ok(Nil)
  assert support.count(sends) == 1
  fixture.publish(
    database,
    scope,
    "a",
    2,
    fixture.skill_md("a", "# Work\n" <> fixture.lesson)
      |> string.replace("Counts rows.", description),
    person,
  )
  assert merge.run(context, scope, "second") == Ok(Nil)
  let assert Ok(request) = process.receive(sends, within: 0)
  assert fixture.is_grouping(request)
  assert string.contains(request, description)
  assert support.count(sends) == 0
}

fn transitory_provider(world: fixture.World, attempts: Int) -> Context {
  let World(context:, sends:, ..) = world
  let outage = process.new_subject()
  process.send(outage, Nil)
  let provider =
    models.provider(fn(request) {
      process.send(sends, request.input)
      case process.receive(outage, within: 0) {
        Ok(Nil) ->
          Error(models.Interrupted(models.Refused(503, models.NotAsked)))
        Error(Nil) -> {
          let output = json.object([#("content", json.string(no_groups))])
          Ok(models.Answer(support.model, json.to_string(output), 100, 27, 0, 0))
        }
      }
    })
  let assert Ok(retry) = models.retry_policy(attempts, 1, 1000, 2000)
  Context(..context, provider: Some(provider), retry:)
}

pub fn a_transient_failure_does_not_memoize_the_question_test() -> Nil {
  use world <- fixture.with_world(fn(_, _, _) { no_groups })
  let World(database:, scope:, person:, sends:, ..) = world
  fixture.two(database, scope, person)
  let context = transitory_provider(world, 1)
  let assert Error(owner.Skills(reason)) = merge.run(context, scope, "first")
  assert string.contains(reason, "OutcomeUnknown")
  assert support.count(sends) == 1
  assert merge.run(context, scope, "second") == Ok(Nil)
  assert support.count(sends) == 1
  assert merge.run(context, scope, "third") == Ok(Nil)
  assert support.count(sends) == 0
}

pub fn an_answer_after_a_provider_retry_is_reused_test() -> Nil {
  use world <- fixture.with_world(fn(_, _, _) { no_groups })
  let World(database:, scope:, person:, sends:, ..) = world
  fixture.two(database, scope, person)
  let context = transitory_provider(world, 2)
  assert merge.run(context, scope, "first") == Ok(Nil)
  assert support.count(sends) == 2
  assert merge.run(context, scope, "second") == Ok(Nil)
  assert support.count(sends) == 0
}

pub fn erasing_the_payer_removes_the_grouping_answer_test() -> Nil {
  use world <- fixture.with_world(fn(_, _, _) { no_groups })
  let World(database:, context:, scope:, person:, ..) = world
  fixture.two(database, scope, person)
  assert merge.run(context, scope, "first") == Ok(Nil)
  let assert Ok([paid]) =
    usage_requests.operations(database, "curator/" <> person)
  assert models.has_answer(database, paid.request_id) == Ok(True)
  let assert Ok(_) =
    erase.person(
      database,
      sessions.postgres_turns(database),
      person,
      by: audit.Installation,
    )
  assert models.has_answer(database, paid.request_id) == Ok(False)
}

pub fn a_malformed_answer_does_not_memoize_the_question_test() -> Nil {
  let first = process.new_subject()
  process.send(first, Nil)
  use world <- fixture.with_world(fn(_, _, _) {
    case process.receive(first, within: 0) {
      Ok(Nil) -> "{}"
      Error(Nil) -> no_groups
    }
  })
  let World(database:, context:, scope:, person:, sends:) = world
  fixture.two(database, scope, person)
  let assert Error(owner.Skills(_)) = merge.run(context, scope, "first")
  assert support.count(sends) == 1
  assert merge.run(context, scope, "second") == Ok(Nil)
  assert support.count(sends) == 1
  assert merge.run(context, scope, "third") == Ok(Nil)
  assert support.count(sends) == 0
}
