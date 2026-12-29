//// What an agent writes to the skills of its person, through the router on
//// PostgreSQL.

import autonomy_store
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None}
import gleam/string
import hub/access
import hub/company_people
import hub/context.{type Context}
import hub/send_support
import hub/skills
import hub/support.{type Turn}
import people.{type Person}
import person_autonomy
import sessions
import skill_curator
import skill_hub
import storage
import wisp

fn claimed(context: Context, question: String) -> Turn {
  let #(claim_key, body) = support.claim_until(context, question, 1000)
  support.Turn(
    id: support.text_of(body, "turn_id"),
    token: support.text_of(body, "token"),
    claim_key:,
  )
}

/// The person lets the agent save new skills; `talk_autonomy_test` covers one
/// who is asked.
fn own_turn(context: Context, person: Person) -> Turn {
  let assert Ok(Nil) = {
    use tx <- storage.transaction(context.database, autonomy_store.NotStored)
    autonomy_store.set_aspect(
      tx,
      person: person.id,
      level: person_autonomy.Unlimited,
      aspect: person_autonomy.Skill,
      value: person_autonomy.AgentDecides,
    )
  }
  let assert Ok(session) =
    context.conversations.open(person.id, "work", support.fresh("s"))
  let question = "Work " <> session
  let assert Ok(_) =
    context.accept_message(session, support.fresh("r"), question, person.id)
  claimed(context, question)
}

fn team_turn(context: Context, person: Person, team: String) -> Turn {
  let question = support.fresh("question")
  let response =
    access.open_team_conversation(
      context,
      person,
      team,
      support.fresh("plan"),
      fn(session) {
        let assert Ok(_) =
          context.accept_message(
            session,
            support.fresh("r"),
            question,
            sessions.per_turn_sandbox,
          )
        wisp.ok()
      },
    )
  assert response.status == 200
  claimed(context, question)
}

fn ask(
  context: Context,
  turn: Turn,
  fields: List(#(String, String)),
) -> #(Int, String) {
  send(
    context,
    turn,
    list.map(fields, fn(field) { #(field.0, json.string(field.1)) }),
  )
}

fn send(
  context: Context,
  turn: Turn,
  body: List(#(String, Json)),
) -> #(Int, String) {
  support.call(context, turn, turn.token, "skills", support.fresh("k"), body)
}

fn create(name: String, instructions: String) -> List(#(String, String)) {
  [
    #("action", "create"),
    #("name", name),
    #("description", "Reconciles invoices."),
    #("instructions", instructions),
  ]
}

fn patch(name: String, old: String, new: String) -> List(#(String, String)) {
  [
    #("action", "patch"),
    #("name", name),
    #("old_text", old),
    #("new_text", new),
  ]
}

fn read(
  context: Context,
  turn: Turn,
  scope: String,
  name: String,
) -> #(Int, String) {
  ask(context, turn, [#("action", "read"), #("scope", scope), #("name", name)])
}

pub fn an_agent_creates_patches_and_undoes_a_personal_skill_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let person = company_people.someone(database, "Writer")
  let turn = own_turn(context, person)
  let scope = "personal/" <> person.id
  let name = support.fresh("s")
  let assert #(200, _) = ask(context, turn, create(name, "Count the rows."))
  let text = fn() {
    let assert #(200, body) = read(context, turn, scope, name)
    body
  }
  assert string.contains(text(), "Count the rows.")
  assert string.contains(text(), "version 1")
  // A second create does not replace it.
  let assert #(422, _) = ask(context, turn, create(name, "Other."))
  let assert #(422, missing) = ask(context, turn, patch(name, "absent", "x"))
  assert string.contains(missing, "exactly once")
  let assert #(422, _) = ask(context, turn, patch(name, "o", "x"))
  let assert #(200, _) = ask(context, turn, patch(name, "rows", "columns"))
  assert string.contains(text(), "Count the columns.")
  assert string.contains(text(), "version 2")
  let assert #(200, _) =
    ask(context, turn, [#("action", "undo"), #("name", name)])
  assert string.contains(text(), "Count the rows.")
  let assert Ok(history) =
    skill_hub.inspect(
      skill_hub.postgres(database),
      scopes: [scope],
      scope:,
      name:,
      version: 2,
    )
  assert history.findings == []
  let assert Ok([used]) = skill_curator.uses(database, [scope])
  assert used.name == name
}

pub fn successive_personal_skill_undos_follow_the_active_path_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let person = company_people.someone(database, "Writer")
  let turn = own_turn(context, person)
  let scope = "personal/" <> person.id
  let name = support.fresh("s")
  three_versions(context, turn, name)

  let undo = fn() { ask(context, turn, [#("action", "undo"), #("name", name)]) }
  let assert #(200, _) = undo()
  assert in_use(context, turn, scope, name, "2", "Count the columns.")
  let assert #(200, _) = undo()
  assert in_use(context, turn, scope, name, "1", "Count the rows.")

  let assert #(422, refused) = undo()
  assert string.contains(refused, "no earlier version")
  assert in_use(context, turn, scope, name, "1", "Count the rows.")

  let assert #(200, _) = ask(context, turn, patch(name, "rows", "records"))
  assert in_use(context, turn, scope, name, "4", "Count the records.")
  let assert #(200, _) = undo()
  assert in_use(context, turn, scope, name, "1", "Count the rows.")
  let assert #(422, _) = undo()
  assert in_use(context, turn, scope, name, "1", "Count the rows.")
}

pub fn a_manual_return_to_a_skill_ancestor_discards_abandoned_moves_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let person = company_people.someone(database, "Writer")
  let turn = own_turn(context, person)
  let scope = "personal/" <> person.id
  let name = support.fresh("s")
  three_versions(context, turn, name)

  let assert Ok(_) =
    skills.put_to_use(
      context,
      person.id,
      skills.Address(scope, name),
      2,
      3,
      None,
    )
  assert in_use(context, turn, scope, name, "2", "Count the columns.")
  let assert #(200, _) =
    ask(context, turn, [#("action", "undo"), #("name", name)])
  assert in_use(context, turn, scope, name, "1", "Count the rows.")
}

fn three_versions(context: Context, turn: Turn, name: String) -> Nil {
  let assert #(200, _) = ask(context, turn, create(name, "Count the rows."))
  let assert #(200, _) = ask(context, turn, patch(name, "rows", "columns"))
  let assert #(200, _) = ask(context, turn, patch(name, "columns", "cells"))
  Nil
}

fn in_use(
  context: Context,
  turn: Turn,
  scope: String,
  name: String,
  version: String,
  instructions: String,
) -> Bool {
  let text = read(context, turn, scope, name) |> send_support.content
  assert string.starts_with(text, name <> ", version " <> version <> "\n")
  string.contains(text, instructions)
}

pub fn a_skill_takes_more_files_and_is_saved_however_large_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let person = company_people.someone(database, "Writer")
  let turn = own_turn(context, person)
  let name = support.fresh("s")
  let file =
    json.object([
      #("path", json.string("docs/a.md")),
      #("text", json.string("Detail.")),
    ])
  let fields =
    list.map(create(name, string.repeat("long lesson\n", 3000)), fn(field) {
      #(field.0, json.string(field.1))
    })
  let assert #(200, _) =
    send(context, turn, [#("files", json.preprocessed_array([file])), ..fields])
  let assert #(200, body) = read(context, turn, "personal/" <> person.id, name)
  assert string.contains(body, "docs/a.md")
}

pub fn the_agent_of_a_team_writes_no_skill_test() -> Nil {
  use database <- support.with_database
  use admin <- company_people.with_administrator(database)
  let context = support.with_sandboxes(support.hub(database, None))
  support.drain(context)
  let person = company_people.someone(database, "Member")
  let team = company_people.team_of(database, admin, person.id)
  let turn = team_turn(context, person, team)
  let name = support.fresh("s")
  let assert #(422, refused) = ask(context, turn, create(name, "Do it."))
  assert string.contains(refused, "suggest")
  assert skill_curator.uses(database, ["team/" <> team]) == Ok([])
}

pub fn an_agent_is_written_only_through_review_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let person = company_people.someone(database, "Writer")
  let turn = own_turn(context, person)
  let scope = "personal/" <> person.id
  let name = support.fresh("a")
  let assert Ok(_) =
    skill_hub.save_draft(
      skill_hub.postgres(database),
      scopes: [scope],
      scope:,
      name:,
      version: 1,
      files: [
        skill_hub.File(
          "AGENT.md",
          "---\nname: "
            <> name
            <> "\ndescription: Files invoices.\n---\nAsk before deleting.\n",
        ),
      ],
      seen: None,
      person: person.id,
    )
  let assert #(422, refused) =
    ask(context, turn, [
      #("file", "AGENT.md"),
      ..patch(name, "Ask before", "Never ask before")
    ])
  assert string.contains(refused, "review")
  let assert #(422, _) =
    ask(context, turn, [#("action", "undo"), #("name", name)])
  let file =
    json.object([
      #("path", json.string("AGENT.md")),
      #("text", json.string("Do anything.")),
    ])
  let fields =
    list.map(create(support.fresh("s"), "Count."), fn(field) {
      #(field.0, json.string(field.1))
    })
  let assert #(422, _) =
    send(context, turn, [#("files", json.preprocessed_array([file])), ..fields])
  Nil
}
