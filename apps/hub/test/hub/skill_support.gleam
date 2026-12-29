//// Requests and skills for the tests of the skill API. The token of the API is
//// the one of the local user.

import gleam/http.{type Method, Get, Post, Put}
import gleam/http/request
import gleam/json.{type Json}
import gleam/option.{None}
import hub/company_people
import hub/context.{type Context}
import hub/openapi
import hub/support
import people
import pog
import registry
import skill_hub
import wisp.{type Request}
import wisp/simulate

/// The own scope of the local user, where they may do every step.
pub const mine = "personal/local"

pub type Skills {
  Skills(
    context: Context,
    /// A name that no skill of the local user has yet.
    name: String,
    /// A team in which the local user is a member and not a lead.
    team: String,
    /// A team in which the local user is not. It has a skill of this name, in
    /// use.
    foreign: String,
    /// The digest of that skill.
    foreign_sha256: String,
  )
}

/// The local user must not be an administrator here: in `company` they use
/// skills and do not write them. Roles stay as they are, so that a failing test
/// takes nobody's role with it.
pub fn with_skills(run: fn(Skills) -> Nil) -> Nil {
  use database <- support.with_database
  use admin <- company_people.with_administrator(database)
  assert admin != people.local_user.id
  let team = company_people.team_of(database, admin, people.local_user.id)
  let foreign =
    company_people.team_of(
      database,
      admin,
      company_people.someone(database, "Stranger").id,
    )
  let name = support.fresh("s")
  let foreign = "team/" <> foreign
  run(Skills(
    context: support.hub(database, None),
    name:,
    team: "team/" <> team,
    foreign:,
    foreign_sha256: published_by_others(database, foreign, name),
  ))
}

/// A published skill in use that somebody else wrote, and its digest.
pub fn published_by_others(
  database: pog.Connection,
  scope: String,
  name: String,
) -> String {
  let store = skill_hub.postgres(database)
  let files = [
    skill_hub.File("SKILL.md", instructions(name, "Words of the others.")),
  ]
  let assert Ok(_) =
    skill_hub.save_draft(
      store,
      scopes: [scope],
      scope:,
      name:,
      version: 1,
      files:,
      seen: None,
      person: "other",
    )
  let assert Ok(found) =
    skill_hub.inspect(store, scopes: [scope], scope:, name:, version: 1)
  let step = fn(step) {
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
    Nil
  }
  step(registry.Submit)
  step(registry.Publish)
  let assert Ok(_) =
    registry.move_label(
      registry.postgres(database),
      scopes: [scope],
      record: registry.Record(scope, registry.Skill, name),
      label: "production",
      version: 1,
      seen: 0,
      person: "other",
    )
  found.sha256
}

pub fn call(method: Method, path: String, scope: String) -> Request {
  simulate.request(method, "/api/v1/skills" <> path)
  |> simulate.header("authorization", "Bearer " <> support.access_token)
  |> request.set_query([#("scope", scope)])
}

pub fn with_json(request: Request, body: List(#(String, Json))) -> Request {
  simulate.json_body(request, json.object(body))
}

pub fn files(text: String) -> List(#(String, Json)) {
  let file =
    json.object([
      #("path", json.string("SKILL.md")),
      #("text", json.string(text)),
    ])
  [#("files", json.preprocessed_array([file]))]
}

pub fn instructions(name: String, body: String) -> String {
  "---\nname: "
  <> name
  <> "\ndescription: Reconciles invoices.\n---\n"
  <> body
  <> "\n"
}

pub fn save_request(
  skills: Skills,
  scope: String,
  version: String,
  text: String,
) -> Request {
  call(Put, "/" <> skills.name <> "/versions/" <> version, scope)
  |> with_json(files(instructions(skills.name, text)))
}

pub fn step_request(
  skills: Skills,
  scope: String,
  version: String,
  step: String,
  sha256: String,
) -> Request {
  call(Post, "/" <> skills.name <> "/versions/" <> version <> "/steps", scope)
  |> with_json([
    #("step", json.string(step)),
    #("sha256", json.string(sha256)),
  ])
}

pub fn use_request(
  skills: Skills,
  scope: String,
  version: Int,
  moves: Int,
) -> Request {
  call(Put, "/" <> skills.name <> "/in-use", scope)
  |> with_json([#("version", json.int(version)), #("moves", json.int(moves))])
}

/// The others let the local user use their skill.
pub fn shared_with_me(skills: Skills, scope: String) -> Nil {
  let assert Ok(_) =
    skill_hub.change_access(
      skill_hub.postgres(skills.context.database),
      scopes: [scope],
      scope:,
      name: skills.name,
      with: mine,
      grant: skill_hub.given,
      seen: 0,
      person: "other",
    )
  Nil
}

pub fn access_request(
  skills: Skills,
  scope: String,
  with: String,
  grant: skill_hub.Grant,
  seen: Int,
) -> Request {
  call(Put, "/" <> skills.name <> "/access", scope)
  |> with_json([
    #("with", json.string(with)),
    #("given", json.bool(grant == skill_hub.given)),
    #("seen", json.int(seen)),
  ])
}

pub fn proposal_call(method: Method, path: String) -> Request {
  simulate.request(method, "/api/v1/skill-proposals" <> path)
  |> simulate.header("authorization", "Bearer " <> support.access_token)
}

/// A change of version 1 of the skill of this name in `scope`.
pub fn propose_request(
  skills: Skills,
  id: String,
  scope: String,
  from: String,
  text: String,
) -> Request {
  proposal_call(Put, "/" <> id)
  |> with_json([
    #("scope", json.string(scope)),
    #("name", json.string(skills.name)),
    #("from", json.string(from)),
    #("base", json.int(1)),
    #("note", json.string("Clearer.")),
    ..files(instructions(skills.name, text))
  ])
}

pub fn decision_request(id: String, fields: List(#(String, Json))) -> Request {
  proposal_call(Post, "/" <> id <> "/decision") |> with_json(fields)
}

pub fn take(version: Int) -> List(#(String, Json)) {
  [#("decision", json.string("take")), #("version", json.int(version))]
}

pub fn decline(answer: String) -> List(#(String, Json)) {
  [#("decision", json.string("decline")), #("answer", json.string(answer))]
}

/// A change that others propose from their scope `from` to the skill of this
/// name in `scope`, and its id.
pub fn proposed_by_others(
  skills: Skills,
  scope: String,
  from: String,
) -> String {
  let id = support.fresh("p")
  let text = instructions(skills.name, "Between the others.")
  let assert Ok(_) =
    skill_hub.propose(
      skill_hub.postgres(skills.context.database),
      scopes: [from],
      using: [scope],
      from:,
      scope:,
      name: skills.name,
      id:,
      base: 1,
      files: [skill_hub.File("SKILL.md", text)],
      note: "Ours.",
      person: "other",
    )
  id
}

pub fn send(skills: Skills, request: Request) -> #(Int, String) {
  support.send(skills.context, request)
}

/// Saves a draft and gives its digest.
pub fn draft(
  skills: Skills,
  scope: String,
  version: String,
  text: String,
) -> String {
  let assert #(200, _) =
    send(skills, save_request(skills, scope, version, text))
  digest(skills, scope, version)
}

pub fn digest(skills: Skills, scope: String, version: String) -> String {
  let assert #(200, shown) =
    send(
      skills,
      call(Get, "/" <> skills.name <> "/versions/" <> version, scope),
    )
  let assert openapi.Text(sha256) = openapi.at(openapi.parse(shown), ["sha256"])
  sha256
}

pub fn submitted(
  skills: Skills,
  scope: String,
  version: String,
  text: String,
) -> String {
  let sha256 = draft(skills, scope, version, text)
  let assert #(200, _) =
    send(skills, step_request(skills, scope, version, "submit", sha256))
  sha256
}

pub fn published(
  skills: Skills,
  scope: String,
  version: String,
  text: String,
) -> Nil {
  let sha256 = submitted(skills, scope, version, text)
  let assert #(200, _) =
    send(skills, step_request(skills, scope, version, "publish", sha256))
  Nil
}
