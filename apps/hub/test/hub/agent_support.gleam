//// Agents that people wrote, and turns in which they answer.

import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None}
import hub/context.{type Context}
import hub/support.{type Turn}
import pog
import registry
import skill_hub

/// Puts the next version into use. `named` are the lines about tools and
/// skills, each with its line break.
pub fn publish(
  database: pog.Connection,
  scope: String,
  name: String,
  version: Int,
  named: String,
  instructions: String,
) -> Nil {
  let store = skill_hub.postgres(database)
  publish_in(store, database, scope, name, version, named, instructions)
}

/// The same in a store that offers images and sizes.
pub fn publish_in(
  store: skill_hub.Store,
  database: pog.Connection,
  scope: String,
  name: String,
  version: Int,
  named: String,
  instructions: String,
) -> Nil {
  let text =
    "---\nname: "
    <> name
    <> "\ndescription: Version "
    <> int.to_string(version)
    <> " of "
    <> scope
    <> ".\n"
    <> named
    <> "---\n"
    <> instructions
    <> "\n"
  let assert Ok(_) =
    skill_hub.save_draft(
      store,
      scopes: [scope],
      scope:,
      name:,
      version:,
      files: [skill_hub.File("AGENT.md", text)],
      seen: None,
      person: "other",
    )
  let assert Ok(found) =
    skill_hub.inspect(store, scopes: [scope], scope:, name:, version:)
  list.each([registry.Submit, registry.Publish], fn(step) {
    let assert Ok(_) =
      skill_hub.change_state(
        store,
        scopes: [scope],
        scope:,
        name:,
        version:,
        sha256: found.sha256,
        step:,
        person: "other",
      )
  })
  put_in_use(database, scope, name, version, version - 1)
}

/// `moves` is how often the version in use has changed before.
pub fn put_in_use(
  database: pog.Connection,
  scope: String,
  name: String,
  version: Int,
  moves: Int,
) -> Nil {
  let assert Ok(_) =
    registry.move_label(
      registry.postgres(database),
      scopes: [scope],
      record: registry.Record(scope, registry.Skill, name),
      label: "production",
      version:,
      seen: moves,
      person: "other",
    )
  Nil
}

/// A message of the local user. The text is its idempotency key too.
pub fn say(
  context: Context,
  session: String,
  text: String,
  agent: String,
) -> #(Int, String) {
  let path = "/api/v1/sessions/" <> session <> "/messages"
  support.send(
    context,
    support.post(path, support.access_token, text, [
      #("text", json.string(text)),
      #("agent", json.string(agent)),
    ]),
  )
}

/// A turn that answers a new message, and what the engine got with it.
pub fn asked(
  context: Context,
  session: String,
  agent: String,
) -> #(Turn, String) {
  let question = support.fresh("question")
  let assert #(202, _) = say(context, session, question, agent)
  claimed(context, question)
}

pub fn claimed(context: Context, question: String) -> #(Turn, String) {
  let #(claim_key, body) = support.claim_until(context, question, 1000)
  let turn =
    support.Turn(
      id: support.text_of(body, "turn_id"),
      token: support.text_of(body, "token"),
      claim_key:,
    )
  #(turn, body)
}
