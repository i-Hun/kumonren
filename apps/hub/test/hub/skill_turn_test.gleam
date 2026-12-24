//// The skills that an agent reads during a turn, through the router on
//// PostgreSQL.

import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/string
import hub/access
import hub/company_people.{someone}
import hub/context.{type Context}
import hub/support.{type Turn}
import people.{type Person}
import pog
import registry
import sessions
import skill_hub
import wisp

fn claimed(context: Context, question: String) -> Turn {
  let #(claim_key, body) = support.claim_until(context, question, 1000)
  support.Turn(
    id: support.text_of(body, "turn_id"),
    token: support.text_of(body, "token"),
    claim_key:,
  )
}

/// A turn of the person's own agent.
fn own_turn(context: Context, person: Person) -> Turn {
  let assert Ok(session) =
    context.conversations.open(person.id, "work", support.fresh("s"))
  let question = "Work " <> session
  let assert Ok(_) =
    context.accept_message(session, support.fresh("r"), question, person.id)
  claimed(context, question)
}

/// A turn of the agent of a team, asked by a member.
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

/// A skill in use whose text names its scope.
fn skill(db: pog.Connection, scope: String, name: String) -> Nil {
  let store = skill_hub.postgres(db)
  let text =
    "---\nname: "
    <> name
    <> "\ndescription: Kept by "
    <> scope
    <> ".\n---\nWords of "
    <> scope
    <> ".\n"
  let assert Ok(_) =
    skill_hub.save_draft(
      store,
      scopes: [scope],
      scope:,
      name:,
      version: 1,
      files: [skill_hub.File("SKILL.md", text)],
      seen: None,
      person: "other",
    )
  let assert Ok(found) =
    skill_hub.inspect(store, scopes: [scope], scope:, name:, version: 1)
  list.each([registry.Submit, registry.Publish], fn(step) {
    let assert Ok(_) =
      skill_hub.change_state(
        store,
        scopes: [scope],
        scope:,
        name:,
        version: 1,
        sha256: found.sha256,
        step:,
        person: "other",
      )
  })
  let assert Ok(_) =
    registry.move_label(
      registry.postgres(db),
      scopes: [scope],
      record: registry.Record(scope, registry.Skill, name),
      label: "production",
      version: 1,
      seen: 0,
      person: "other",
    )
  Nil
}

fn ask(
  context: Context,
  turn: Turn,
  fields: List(#(String, String)),
) -> #(Int, String) {
  let body = list.map(fields, fn(field) { #(field.0, json.string(field.1)) })
  support.call(context, turn, turn.token, "skills", support.fresh("k"), body)
}

fn list_named(context: Context, turn: Turn, words: String) -> String {
  let assert #(200, body) =
    ask(context, turn, [#("action", "list"), #("words", words)])
  body
}

fn read(context: Context, turn: Turn, scope: String, name: String) {
  ask(context, turn, [
    #("action", "read"),
    #("scope", scope),
    #("name", name),
  ])
}

pub fn an_agent_reads_only_what_its_person_may_use_test() {
  use db <- support.with_database
  let context = support.hub(db, None)
  let person = someone(db, "Reader")
  let own = "personal/" <> person.id
  let theirs = "personal/" <> someone(db, "Other").id
  let name = support.fresh("s")
  skill(db, own, name)
  skill(db, theirs, name)
  let turn = own_turn(context, person)
  let found = list_named(context, turn, name)
  assert string.contains(found, own <> " " <> name)
  assert !string.contains(found, theirs)
  let assert #(200, text) = read(context, turn, own, name)
  assert string.contains(text, "Words of " <> own)
  assert read(context, turn, theirs, name)
    == #(404, "{\"error\":\"unknown_skill\"}")
  let assert Ok(_) =
    skill_hub.change_access(
      skill_hub.postgres(db),
      scopes: [theirs],
      scope: theirs,
      name:,
      with: own,
      given: True,
      seen: 0,
      person: "other",
    )
  let assert #(200, shared) = read(context, turn, theirs, name)
  assert string.contains(shared, "Words of " <> theirs)
}

pub fn the_agent_of_a_team_reads_nothing_of_the_person_test() {
  use db <- support.with_database
  let context = support.with_sandboxes(support.hub(db, None))
  support.drain(context)
  use admin <- company_people.with_administrator(db)
  let person = someone(db, "Member")
  let team = "team/" <> company_people.team_of(db, admin, person.id)
  let own = "personal/" <> person.id
  let name = support.fresh("s")
  skill(db, own, name)
  skill(db, team, name)
  let turn = team_turn(context, person, string.replace(team, "team/", ""))
  let found = list_named(context, turn, name)
  assert string.contains(found, team <> " " <> name)
  assert !string.contains(found, own)
  let assert #(200, _) = read(context, turn, team, name)
  assert read(context, turn, own, name)
    == #(404, "{\"error\":\"unknown_skill\"}")
}

pub fn a_request_without_an_action_is_refused_test() {
  use db <- support.with_database
  let context = support.hub(db, None)
  let turn = own_turn(context, someone(db, "Reader"))
  assert ask(context, turn, [#("action", "write")])
    == #(422, "{\"error\":\"invalid_body\"}")
}
