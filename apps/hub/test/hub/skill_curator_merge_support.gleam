//// Skills, their owners and a local model for the curator merge tests.

import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/company_people
import hub/context.{type Context}
import hub/support
import models
import pog
import registry
import skill_curation.{Overrides}
import skill_curator
import skill_hub

pub const lesson = "Count every row twice."

const limits = "Ask before deleting."

pub const groups = "{\"groups\":[{\"into\":\"a\",\"names\":[\"b\"]}]}"

pub fn skill_md(name: String, body: String) -> String {
  "---\nname: " <> name <> "\ndescription: Counts rows.\n---\n" <> body
}

pub fn rewritten(files: List(#(String, String))) -> String {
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

pub fn is_grouping(input: String) -> Bool {
  let assert Ok(messages) =
    json.parse(
      input,
      decode.at(
        ["messages"],
        decode.list(decode.at(["content"], decode.string)),
      ),
    )
  list.any(messages, string.contains(_, "You find skills"))
}

pub fn similar(input: String) -> String {
  case is_grouping(input) {
    True -> groups
    False ->
      rewritten([
        #(
          "SKILL.md",
          skill_md("a", "# Work\n" <> lesson <> "\n" <> limits <> "\n"),
        ),
      ])
  }
}

pub type World {
  World(
    database: pog.Connection,
    context: Context,
    person: String,
    scope: String,
    sends: Subject(String),
  )
}

pub fn with_world(
  answer: fn(pog.Connection, String, String) -> String,
  run: fn(World) -> Nil,
) -> Nil {
  use database <- support.with_database
  let person = company_people.someone(database, "Curated").id
  with_scope(database, person, "personal/" <> person, answer, run)
}

pub fn with_team(
  answer: fn(pog.Connection, String, String) -> String,
  run: fn(World) -> Nil,
) -> Nil {
  use database <- support.with_database
  use admin <- company_people.with_administrator(database)
  let person = company_people.someone(database, "Lead").id
  let team = company_people.team_of(database, admin, person)
  company_people.lead(database, admin, team, person)
  with_scope(database, person, "team/" <> team, answer, run)
}

fn with_scope(
  database: pog.Connection,
  person: String,
  scope: String,
  answer: fn(pog.Connection, String, String) -> String,
  run: fn(World) -> Nil,
) -> Nil {
  let sends = process.new_subject()
  let context =
    support.hub(database, Some(model(sends, answer(database, scope, _))))
  let wanted =
    Overrides(
      ..skill_curation.unset,
      limit_bytes: Some(4000),
      target_bytes: Some(2000),
    )
  let assert Ok(Nil) =
    skill_curator.save_settings(
      database,
      skill_curation.owner_of(scope),
      wanted,
      by: "test",
    )
  run(World(database, context, person, scope, sends))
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

pub fn runs(world: World) -> List(skill_curator.Run) {
  let assert Ok(runs) = skill_curator.runs(world.database, [world.scope], 20)
  runs
}

pub fn two(database: pog.Connection, scope: String, person: String) -> Nil {
  publish(database, scope, "a", 1, skill_md("a", "# Work\n" <> lesson), person)
  publish(database, scope, "b", 1, skill_md("b", "# Work\n" <> limits), person)
}

/// A new version of a skill, put to use.
pub fn publish(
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

pub fn review(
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

pub fn use_version(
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

pub fn in_use(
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
