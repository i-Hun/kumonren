//// The curator on PostgreSQL with a fake model: rebuild, merge, archive and
//// their way back.

import gleam/erlang/process.{type Subject}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import gleam/time/timestamp
import hub/company_people
import hub/context.{type Context}
import hub/curator/rebuild
import hub/curator/settle
import hub/curator/undo
import hub/skill_curator
import hub/support
import models
import pog
import registry
import skill_curation.{Overrides}
import skill_curator as curation_store
import skill_hub

const lesson = "Count every row twice."

/// Past the smallest limit of 4000 bytes.
fn padding() -> String {
  string.repeat("Some detail of the work.\n", 200)
}

fn skill_md(name: String, body: String) -> String {
  "---\nname: " <> name <> "\ndescription: Counts rows.\n---\n" <> body
}

fn large(name: String) -> String {
  skill_md(name, "# Work\n" <> lesson <> "\n" <> padding())
}

/// The answer that keeps every line of `large`.
fn short(name: String) -> String {
  rewritten([
    #("SKILL.md", skill_md(name, "# Work\nSee [detail](docs/detail.md).\n")),
    #("docs/detail.md", lesson <> "\n" <> padding()),
  ])
}

fn rewritten(files: List(#(String, String))) -> String {
  json.object([
    #(
      "files",
      json.array(files, fn(file) {
        json.object([
          #("path", json.string(file.0)),
          #("text", json.string(file.1)),
        ])
      }),
    ),
  ])
  |> json.to_string
}

/// A model that answers each request with `answer`, and reports each send.
fn model(
  sends: Subject(String),
  answer: fn(String) -> String,
) -> models.Provider {
  models.provider(fn(request) {
    process.send(sends, request.input)
    let output =
      json.object([
        #("content", json.string(answer(request.input))),
        #("tool_calls", json.preprocessed_array([])),
      ])
      |> json.to_string
    Ok(models.Answer(support.model, output, 100, 27, 0, 0))
  })
}

type World {
  World(
    database: pog.Connection,
    context: Context,
    person: String,
    scope: String,
    sends: Subject(String),
  )
}

fn with_world(
  answer: fn(pog.Connection, String, String) -> String,
  run: fn(World) -> Nil,
) -> Nil {
  use database <- support.with_database
  let person = company_people.someone(database, "Curated").id
  let scope = "personal/" <> person
  let sends = process.new_subject()
  let provider = model(sends, answer(database, scope, _))
  let context = support.hub(database, Some(provider))
  set(database, scope)
  run(World(database, context, person, scope, sends))
}

fn set(database: pog.Connection, scope: String) -> Nil {
  let wanted =
    Overrides(
      ..skill_curation.unset,
      limit_bytes: Some(4000),
      target_bytes: Some(2000),
    )
  let assert Ok(Nil) =
    curation_store.save_settings(
      database,
      skill_curation.owner_of(scope),
      wanted,
      by: "test",
    )
  Nil
}

/// A new version of a skill, put to use.
fn publish(
  database: pog.Connection,
  scope: String,
  name: String,
  version: Int,
  text: String,
  author: String,
) -> Nil {
  let store = skill_hub.postgres(database)
  let assert Ok(_) =
    skill_hub.save_draft(
      store,
      scopes: [scope],
      scope:,
      name:,
      version:,
      files: [skill_hub.File("SKILL.md", text)],
      seen: None,
      person: author,
    )
  review(database, scope, name, version, [registry.Submit, registry.Publish])
  use_version(database, scope, name, version, version - 1, author)
}

fn review(
  database: pog.Connection,
  scope: String,
  name: String,
  version: Int,
  steps: List(registry.Step),
) -> Nil {
  let store = skill_hub.postgres(database)
  let assert Ok(found) =
    skill_hub.inspect(store, scopes: [scope], scope:, name:, version:)
  use step <- list.each(steps)
  let assert Ok(_) =
    skill_hub.change_state(
      store,
      scopes: [scope],
      scope:,
      name:,
      version:,
      sha256: found.sha256,
      step:,
      person: "lead",
    )
  Nil
}

fn use_version(
  database: pog.Connection,
  scope: String,
  name: String,
  version: Int,
  seen: Int,
  person: String,
) -> Nil {
  let assert Ok(_) =
    registry.move_label(
      registry.postgres(database),
      scopes: [scope],
      record: registry.Record(scope, registry.Skill, name),
      label: "production",
      version:,
      seen:,
      person:,
    )
  Nil
}

fn in_use(
  database: pog.Connection,
  scope: String,
  name: String,
) -> Option(#(Int, List(String))) {
  case
    skill_hub.read_skill(
      skill_hub.postgres(database),
      scopes: [scope],
      scope:,
      name:,
      label: "production",
    )
  {
    Ok(skill) ->
      Some(#(skill.version, list.map(skill.files, fn(file) { file.path })))
    Error(_) -> None
  }
}

fn runs(world: World) -> List(curation_store.Run) {
  let assert Ok(runs) = curation_store.runs(world.database, [world.scope], 20)
  runs
}

fn drain(sends: Subject(String)) -> Int {
  support.count(sends)
}

pub fn a_large_skill_is_rebuilt_and_undone_in_one_step_test() -> Nil {
  use world <- with_world(fn(_, _, _) { short("work") })
  let World(database:, context:, scope:, person:, ..) = world
  publish(database, scope, "work", 1, large("work"), person)
  assert rebuild.run(context, scope, "work", 1) == Ok(rebuild.Done)
  assert in_use(database, scope, "work")
    == Some(#(2, ["SKILL.md", "docs/detail.md"]))
  let assert [run] = runs(world)
  assert run.state == "done"
  assert run.kind == "rebuild"
  assert run.report.moved != []
  // The new version is under the limit: nothing more to do.
  assert rebuild.run(context, scope, "work", 2) == Ok(rebuild.Done)
  assert drain(world.sends) == 1
  assert undo.run(context, run, person) == Ok(Nil)
  assert in_use(database, scope, "work") == Some(#(1, ["SKILL.md"]))
  let assert [undone] = runs(world)
  assert undone.state == "undone"
}

pub fn an_answer_that_loses_a_line_changes_nothing_and_is_not_repeated_without_end_test() -> Nil {
  use world <- with_world(fn(_, _, _) {
    rewritten([#("SKILL.md", skill_md("work", "# Work\n"))])
  })
  let World(database:, context:, scope:, person:, ..) = world
  publish(database, scope, "work", 1, large("work"), person)
  let attempt = fn() { rebuild.run(context, scope, "work", 1) }
  list.each([1, 2, 3], fn(_) {
    let assert Ok(rebuild.Failed(reason)) = attempt()
    assert string.contains(reason, "lost")
  })
  assert attempt() == Ok(rebuild.Done)
  assert drain(world.sends) == 3
  assert in_use(database, scope, "work") == Some(#(1, ["SKILL.md"]))
  assert list.map(runs(world), fn(run) { run.state })
    == ["failed", "failed", "failed"]
}

pub fn an_edit_made_meanwhile_is_not_overwritten_test() -> Nil {
  use world <- with_world(fn(database, scope, _) {
    publish(database, scope, "work", 2, large("work") <> "Newer.\n", "p")
    short("work")
  })
  let World(database:, context:, scope:, person:, ..) = world
  publish(database, scope, "work", 1, large("work"), person)
  let assert Ok(rebuild.Failed(reason)) = rebuild.run(context, scope, "work", 1)
  assert reason == "edited meanwhile"
  assert in_use(database, scope, "work") == Some(#(2, ["SKILL.md"]))
}

pub fn a_skill_with_an_open_draft_is_left_alone_test() -> Nil {
  use world <- with_world(fn(_, _, _) { short("work") })
  let World(database:, context:, scope:, person:, ..) = world
  publish(database, scope, "work", 1, large("work"), person)
  let assert Ok(_) =
    skill_hub.save_draft(
      skill_hub.postgres(database),
      scopes: [scope],
      scope:,
      name: "work",
      version: 2,
      files: [skill_hub.File("SKILL.md", large("work") <> "Draft.\n")],
      seen: None,
      person:,
    )
  assert rebuild.run(context, scope, "work", 1) == Ok(rebuild.Done)
  assert drain(world.sends) == 0
}

pub fn a_team_skill_gets_a_proposal_only_test() -> Nil {
  use database <- support.with_database
  use admin <- company_people.with_administrator(database)
  let person = company_people.someone(database, "Lead").id
  let scope = "team/" <> company_people.team_of(database, admin, person)
  let sends = process.new_subject()
  let context =
    support.hub(database, Some(model(sends, fn(_) { short("work") })))
  set(database, scope)
  publish(database, scope, "work", 1, large("work"), person)
  assert rebuild.run(context, scope, "work", 1) == Ok(rebuild.Done)
  assert in_use(database, scope, "work") == Some(#(1, ["SKILL.md"]))
  let assert Ok([run]) = curation_store.runs(database, [scope], 10)
  assert run.state == "proposed"
  // While it waits there is no second proposal and no second request.
  assert rebuild.run(context, scope, "work", 1) == Ok(rebuild.Done)
  assert drain(sends) == 1
  review(database, scope, "work", 2, [registry.Publish])
  use_version(database, scope, "work", 2, 1, person)
  assert settle.run(context, scope, timestamp.system_time()) == Ok(Nil)
  let assert Ok([settled]) = curation_store.runs(database, [scope], 10)
  assert settled.state == "done"
}

pub fn a_rejected_rebuild_is_not_proposed_again_test() -> Nil {
  use database <- support.with_database
  use admin <- company_people.with_administrator(database)
  let person = company_people.someone(database, "Lead").id
  let scope = "team/" <> company_people.team_of(database, admin, person)
  let sends = process.new_subject()
  let context =
    support.hub(database, Some(model(sends, fn(_) { short("work") })))
  set(database, scope)
  publish(database, scope, "work", 1, large("work"), person)
  assert rebuild.run(context, scope, "work", 1) == Ok(rebuild.Done)
  review(database, scope, "work", 2, [registry.Reject])
  assert settle.run(context, scope, timestamp.system_time()) == Ok(Nil)
  assert rebuild.run(context, scope, "work", 1) == Ok(rebuild.Done)
  assert drain(sends) == 1
}

pub fn a_rebuild_that_is_turned_off_or_excluded_asks_nothing_test() -> Nil {
  use world <- with_world(fn(_, _, _) { short("work") })
  let World(database:, context:, scope:, person:, ..) = world
  publish(database, scope, "work", 1, large("work"), person)
  let assert Ok(Nil) =
    curation_store.exclude(database, scope, "work", True, by: person)
  assert rebuild.run(context, scope, "work", 1) == Ok(rebuild.Done)
  let assert Ok(Nil) =
    curation_store.exclude(database, scope, "work", False, by: person)
  let off =
    Overrides(
      ..skill_curation.unset,
      limit_bytes: Some(4000),
      rebuild: Some(False),
    )
  let assert Ok(Nil) =
    curation_store.save_settings(
      database,
      skill_curation.owner_of(scope),
      off,
      by: person,
    )
  assert rebuild.run(context, scope, "work", 1) == Ok(rebuild.Done)
  assert drain(world.sends) == 0
  assert runs(world) == []
}

/// The job of a pass asks for one job for each version over the limit.
pub fn a_pass_asks_for_the_rebuild_of_a_large_skill_test() -> Nil {
  use world <- with_world(fn(_, _, _) { short("work") })
  let World(database:, context:, scope:, person:, ..) = world
  publish(database, scope, "work", 1, large("work"), person)
  let now = timestamp.system_time()
  assert skill_curator.curate(context, scope, "p1", now) == Ok(Nil)
  assert skill_curator.curate(context, scope, "p2", now) == Ok(Nil)
  assert list.length(skill_curator.workers(context)) == 2
  assert skill_curator.schedule(context, now) == Ok(Nil)
}
