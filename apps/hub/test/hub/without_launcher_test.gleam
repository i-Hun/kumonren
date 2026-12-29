//// The personal agent on an installation without a launcher, and what becomes
//// of its turns and conversations when a launcher is added.

import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None}
import hub/access
import hub/company_people
import hub/context.{type Context, Context}
import hub/support
import identity
import people.{type Person}
import rights
import sessions

/// A hub without a launcher.
fn with_hub(run: fn(Context) -> Nil) -> Nil {
  use database <- support.with_database
  let context =
    Context(..support.hub(database, None), is_active: fn(_) { Ok(True) })
  support.drain(context)
  run(context)
}

fn sandbox(body: String) -> Option(#(String, String)) {
  let granted = {
    use name <- decode.field("name", decode.string)
    use key <- decode.field("key", decode.string)
    decode.success(#(name, key))
  }
  let assert Ok(sandbox) =
    json.parse(body, decode.at(["sandbox"], decode.optional(granted)))
  sandbox
}

fn grant(context: Context, body: String) -> identity.Grant {
  let assert Ok(grant) =
    identity.verify_turn_token(
      context.turn_key,
      context.clock,
      support.text_of(body, "token"),
      support.text_of(body, "turn_id"),
    )
  grant
}

fn turn(body: String, claim_key: String) -> support.Turn {
  support.Turn(
    id: support.text_of(body, "turn_id"),
    token: support.text_of(body, "token"),
    claim_key:,
  )
}

fn finish(context: Context, turn: support.Turn) -> #(Int, String) {
  support.call(context, turn, turn.token, "finish", "finish", [
    #("answer", json.string("{\"text\":\"done\"}")),
    #("private_draft", json.string("")),
  ])
}

/// A message of a person in their conversation.
/// Gives the session and the claim of its turn.
fn asked(context: Context, person: Person, name: String) -> #(String, String) {
  let question = support.fresh("question")
  let assert Ok(id) = access.conversation(context, person.id, name)
  let assert Ok(_) =
    context.accept_message(id, support.fresh("r"), question, person.id)
  #(id, support.claim_until(context, question, 1000).1)
}

pub fn the_personal_agent_works_without_a_sandbox_test() -> Nil {
  use context <- with_hub
  let id = support.fresh("s")
  let #(key, body) = support.open_and_claim(context, id)
  let signed = grant(context, body)
  assert signed.agent == "personal"
  assert signed.tools
    == [
      "ask",
      "task_comment",
      "ask_agent",
      "recall",
      "remember",
      "schedule",
      "conversation_mode",
      "session_search",
    ]
  assert json.parse(body, decode.at(["tools"], decode.list(decode.string)))
    == Ok(signed.tools)
  assert sandbox(body) == None
  let assert #(200, _) = finish(context, turn(body, key))
  assert support.states(context, id)
    == [sessions.Done("{\"text\":\"done\"}", "")]
}

pub fn a_conversation_gets_a_sandbox_when_a_launcher_is_added_test() -> Nil {
  use context <- with_hub
  let company =
    people.Person(
      id: support.fresh("ann"),
      issuer: "https://login.example",
      subject: "ann",
      name: "Ann",
    )
  use person <- list.each([people.local_user, company])
  let name = support.fresh("s")
  let #(session, body) = asked(context, person, name)
  assert sandbox(body) == None
  let assert #(200, _) = finish(context, turn(body, ""))

  let later = support.with_sandboxes(context)
  let #(same, body) = asked(later, person, name)
  assert same == session
  let key = identity.sandbox_key(secret: "test", name: person.id)
  assert sandbox(body) == option.Some(#(person.id, key))
  assert grant(later, body).agent == "personal"
  let assert #(200, _) = finish(later, turn(body, ""))
  Nil
}

pub fn a_turn_that_began_without_a_sandbox_ends_without_one_test() -> Nil {
  use context <- with_hub
  let id = support.fresh("s")
  let #(key, body) = support.open_and_claim(context, id)
  let first = turn(body, key)
  let later = support.with_sandboxes(context)
  // Its engine asks again with the same key.
  let assert #(200, again) = support.claim(later, key)
  assert support.text_of(again, "turn_id") == first.id
  assert sandbox(again) == None

  let assert #(200, _) =
    support.call(later, first, first.token, "release", "release", [])
  let next = support.fresh("claim")
  let assert #(200, body) = support.claim(later, next)
  assert support.text_of(body, "turn_id") == first.id
  assert sandbox(body) == None
  let assert #(200, _) = finish(later, turn(body, next))
  assert support.states(context, id)
    == [sessions.Done("{\"text\":\"done\"}", "")]
}

/// The agent of a team works only in a sandbox of its own. A turn of a team
/// that names none must not run as the personal agent of its member.
pub fn a_team_turn_without_a_sandbox_fails_test() -> Nil {
  use context <- with_hub
  use admin <- company_people.with_administrator(context.database)
  let person = people.local_user.id
  let team = company_people.team_of(context.database, admin, person)
  let assert Ok(id) =
    rights.open_team_session(
      rights.postgres(context.database),
      person:,
      team:,
      name: support.fresh("plan"),
      new_id: support.fresh("session"),
    )
  let assert Ok(_) = context.accept_message(id, "r", "hello", person)
  assert support.claim(context, support.fresh("claim")) == #(204, "")
  assert support.states(context, id) == [sessions.Failed("no_own_sandbox")]
}
